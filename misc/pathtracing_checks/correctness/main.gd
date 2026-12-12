extends Node3D
# Small correctness cases for the path tracer, each against the rasterizer with --raster.
#   --case=emissive    three texture-less emissive boxes, energy 1, 4 and 16, in a dim world: three brightnesses.
#   --case=skynocube   sky background with ambient and reflection sources disabled: the sky keeps its gradient.
#   --case=bgcolor     Environment.BG_COLOR (blue) background: blue, not black.
#   --case=castshadow  three boxes over the floor, cast_shadow off, shadows only, on: the left box and no shadow under
#                      it, no middle box and its shadow, the right box and its shadow.
#   --case=lights_select  one sample, two bounces. The sun must stay steady through both phases. First, overlapping
#                      red and blue spots must add both colours. Then a finite green spot must brighten its patch
#                      and a negative spot must darken its own. Prints PASS/FAIL and exits with code 1 on failure.
#   --case=triplanar   a box and a sphere with a checker in StandardMaterial3D triplanar mapping, scaled 2x.
#   --case=glass      a glass ball (custom shader, uniform int rt_medium = 1, medium 1 of IOR 1.5, cull_disabled) before a checker
#                      wall: traced, the wall shows through it upside down and magnified; raster draws a black ball (a dielectric has no diffuse colour: ALBEDO 0).
#   --case=glassabs   two absorbing glass bodies (an amber ball by the shader's default absorption, a green-blue bar
#                      by the material's) and their tinted shadows under the sun; raster draws black bodies.
#   --case=haze       a box of scattering medium (rt_medium 4) around an omni light in a dim world: a glow of
#                      single-scattered light; raster draws a dark box.
#   --case=glassmove  glass with the checker wall sliding to and fro behind the ball: with --rr, the wall seen
#                      through the ball should not ghost or smear.
#   --case=panemove   a thick glass slab turned 55 degrees before a still checker wall, the camera sliding to and fro
#                      (--still: the camera stays): with --mv the wall seen through the slab moves as the wall beside it
#                      does (still: no colour anywhere); with --rr it should not smear.
#   --case=water      a pool of water (medium 5: index 1.33, absorbing red most) over a checker floor and a box, under the
#                      sun; --caustics adds a made-up caustics volume (rt_caustics_volume: bright and dark bands across
#                      x) matched to the sun by rt_caustics_light_0_position: traced, the floor and the box under water
#                      show the bands in the sunlight and none in shadow or out of the water.
#   --case=coat       three spheres in a custom shader: left a red base under CLEARCOAT 1 (rough 0.1), middle the same
#                      without, right SSS_STRENGTH 1 (a pale body, orange transmittance colour, 5 cm mean free path) lit
#                      from behind by an omni light: traced and raster both show the coat's sharp sun highlight on the
#                      left only, and the right sphere glowing orange round its rim, traced.
#   --under (with --case=water) puts the camera under the water (rt_camera_medium 5): the floor and box tinted, the
#                      water's surface seen from below.
#   --case=paint      three panels facing the camera in a pickup truck's charcoal metallic paint (base 0.105 linear, metallic
#                      0.72, roughness 0.26): left with its clear coat (1.0, roughness 0.2), middle without, right the same
#                      but metallic 0: --rr should keep each as dark as without the denoiser (probes at the panels).
#   --case=fluor      a dim world and a blue omni light with violet (light_violet_energy 2) over three grey spheres: left
#                      FLUORESCENCE green, middle blue, right none. Traced, the left glows green, the middle blue (from the
#                      violet alone), the right only blue-lit; raster has no FLUORESCENCE (all three blue-lit).
#   --case=fluorderiv two grey spheres under the same lamp, both writing FLUORESCENCE green on the odd pixel columns only
#                      (FRAGCOORD.x); the left one's shader also takes a derivative (fwidth), so the tracer runs it at
#                      the two neighbour pixels before the hit, the right one's does not. Both must glow on the odd
#                      columns alone: what a neighbour run wrote must not be left in the hit's outputs. Traced at full
#                      size (no --sr, --rr) it prints each sphere's mean green over even and odd columns and
#                      FLUORDERIV CHECK PASS or FAIL (exit 1).
#   --case=grazing    the camera low over a long plane in a custom shader whose texture() reads a grey speckled with
#                      single bright texels (an aggregate), 60 repeats over 40 m: with --sr (DLSS super resolution from
#                      half size) or --rr the far plane should be an even grey as far as its mips go, with no single-pixel
#                      glints; prints the share of glint pixels (over 1.5 times the mean) and the mean in the lower half.
#                      --ptbias=<f> sets rendering/pathtracing/texture_mipmap_bias (-2 is what the raster's DLSS bias
#                      gave the tracer at half size before it kept its own samplers).
#   --case=emissivetex a dim world and a panel whose emission is a fine pattern (stripes and a grid, energy 4 over a dark
#                      base): with --rr the pattern should stay as sharp as without the denoiser; prints the pattern's
#                      contrast (the bright stripes' mean over the dark ones') across the panel's middle.
#   --case=tailgate   a pickup truck's paint (charcoal metallic 0.72, roughness 0.26, clear coat 0.42) on an upright panel
#                      seen from above and behind as the chase camera sees the tailgate, over a sunlit grey floor, the
#                      picture kept linear (HDR 2D): prints the panel's mean and 99th percentile over a patch. Compare
#                      no upscaler at --spp=64 against --sr and --rr (--spp=1): all three should agree on the mean.
#                      --bumper adds the truck's chrome step bumper below and behind it, the sun behind the camera:
#                      its sun glare thrown onto the panel is rare bright samples that --sr loses a third of;
#                      --ptset=secondary_roughness_min:0.4 (path regularization) should bring --sr to the reference.
#                      --floor-albedo=<v> makes the floor a custom shader of ALBEDO v and the panel matte grey: at 3 the panel must read as at 1
#                      (a surface reached by a rough bounce reflects at most what reaches it).
#   --case=furnace   a closed world of radiance 1 and no lights; eight spheres (white Lambertian, white plastic, white
#                      mirror, white rough metal, coated white metal, the truck's paint, clear glass, coated white
#                      plastic): none may come out brighter than 1. --accum=<n> averages the last n frames.
#   --case=normalbuf the normal-roughness buffer screen-space shaders read, in its debug view: traced as raster.
#   --case=ortho     an orthogonal camera over boxes of three heights: traced (and --rr, --sr) as raster.
#   --case=skin      a skinned column bending to and fro beside a still box: traced as raster, its bent shadow; with
#                      --mv motion on the bending half only; with --rr no smear (--still holds the pose).
#   --case=vertex    a plane whose vertex() bends it into a wave (captured geometry) and keeps the height it read
#                      in a varying: all green, as raster; red crests and blue troughs mean vertex() ran on the bent copy.
#   --case=overlay   rendering/pathtracing/raster_overlay_layers = layer 2: orange spheres and thin rods on layer 2 are
#                      rasterized over the traced frame. The near sphere in front of the box shows, the one behind the box
#                      does not, the one behind the glass slab shows through it (unrefracted), the lit one at the left
#                      is lit; the rods stay unbroken (with --rr: 4x MSAA, their depth traced at each sample) and pass
#                      behind the box. Prints each sphere's centre pixel (near, behind, glass, lit): behind must be the box.
#   --case=slab      a thin slab (one quad, uniform int rt_slab_medium = 2, rt_slab_thickness_m 0.1) on the left and a box
#                      of the same glass 0.1 m thick on the right, both turned 40 degrees before a checker wall: traced,
#                      the two tint and shift the wall alike (--noshift: the slab's ray not shifted, rt_slab_shifts_ray).
#   --case=helperdiscard ten quads before a blue background, discarding on their right halves inside helper functions
#                      (void, nested, non-void, blend_premul_alpha + depth_draw_always, short-circuit &&, struct return,
#                      for-update with continue, multi-declarator + ternary, arg eval order + inout index capture,
#                      and primary fwidth discard + alpha scissor): prints PASS/FAIL (exit 1).
# --shot=<png> saves frame --frames=<n> (default 60) and prints the mean of a few probe pixels.
var frames := 0
var want := 60
var shot := ""
var which := "emissive"
var probes: Array[Vector2] = []
var moving_wall: Node3D = null   # glassmove: the checker wall slides sideways 1.5 m/s behind the glass ball
var pattern := false             # emissivetex: the emissive stripes' contrast across the panel's middle
var patch := Rect2()               # tailgate: a patch whose linear mean and 99th percentile are printed
var measure := false             # grazing: the glint share and mean of the lower half
var moving_cam: Camera3D = null  # panemove: the camera slides sideways, looking at the same point
var furnace: Array = []          # furnace: each sphere's label, centre, and its pixels' running sums
var furnace_cam: Camera3D = null
var skin_skel: Skeleton3D = null   # skin: bone 1 bends to and fro
var accum := 1                   # --accum=<n>: the furnace's numbers are the mean of the last n frames
var stripes: Array[Vector3] = []   # fluorderiv: the spheres' centres, the one taking a derivative first, then the control
var stripes_cam: Camera3D = null
var helperdiscard_quads: Array[Vector3] = []
var helperdiscard_cam: Camera3D = null
var sun_only: Image
var two_spots: Image
var exit_code := 0

func _ready():
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--shot="): shot = a.substr(7)
		if a.begins_with("--frames="): want = int(a.substr(9))
		if a.begins_with("--case="): which = a.substr(7)
		if a.begins_with("--accum="): accum = int(a.substr(8))
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	var rt_enabled := not args.has("--raster")
	env.set("pathtracing_enabled", rt_enabled)
	env.set("pathtracing_denoiser", 1 if args.has("--rr") else 0)
	if args.has("--mv"):
		# --mv: every pixel coloured by its motion vector (hue the way, brightness how far; black still, white NaN)
		ProjectSettings.set_setting("rendering/pathtracing/debug_motion_vectors_per_pixel", true)
		get_viewport().debug_draw = Viewport.DEBUG_DRAW_MOTION_VECTORS
	for a in args:
		if a.begins_with("--guide="):
			# --guide=diffuse|specular|normal: show that ray reconstruction guide image instead of the picture (with --rr)
			get_viewport().debug_draw = {"diffuse": Viewport.DEBUG_DRAW_DLSS_RR_DIFFUSE_ALBEDO, "specular": Viewport.DEBUG_DRAW_DLSS_RR_SPECULAR_ALBEDO,
				"normal": Viewport.DEBUG_DRAW_DLSS_RR_NORMAL_ROUGHNESS}[a.substr(8)]
	if args.has("--sr"):
		# --sr: DLSS super resolution from half the output's size, no denoiser
		get_viewport().set("scaling_3d_mode", 6)
		get_viewport().set("scaling_3d_scale", 0.5)
	for a in args:
		if a.begins_with("--ptdebug="):
			env.set("pathtracing_debug_mode", int(a.substr(10)))   # --ptdebug=<n>: Environment.pathtracing_debug_mode
		if a.begins_with("--ptset="):
			# --ptset=<key>:<value>: rendering/pathtracing/<key> (repeatable)
			var kv := a.substr(8).split(":")
			ProjectSettings.set_setting("rendering/pathtracing/" + kv[0], float(kv[1]))
		if a.begins_with("--ptbias="):
			ProjectSettings.set_setting("rendering/pathtracing/texture_mipmap_bias", float(a.substr(9)))
	if args.has("--rr"):
		# --rr: DLSS ray reconstruction from half the output's size (the 5070 Ti needs the other NVIDIA GPUs hidden:
		# LINUX_PATHTRACING.md, "Two NVIDIA GPUs")
		get_viewport().set("scaling_3d_mode", 6)
		get_viewport().set("scaling_3d_scale", 0.5)
	var spp := 4
	for a in args:
		if a.begins_with("--spp="): spp = int(a.substr(6))
	env.set("pathtracing_samples_per_pixel", spp)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 2.5, 6)
	add_child(cam)
	cam.look_at(Vector3(0, 0.5, 0))
	# The media dielectrics name by id (rt_medium): global shader parameters rt_medium_<n>_* (n 1 to 7)
	for m in [[1, 1.5, Vector3.ZERO], [2, 1.5, Vector3(0.2, 1.5, 3.0)], [3, 1.5, Vector3(2.0, 0.6, 0.3)]]:
		RenderingServer.global_shader_parameter_add("rt_medium_%d_index_of_refraction" % m[0], RenderingServer.GLOBAL_VAR_TYPE_FLOAT, m[1])
		RenderingServer.global_shader_parameter_add("rt_medium_%d_absorption_per_m" % m[0], RenderingServer.GLOBAL_VAR_TYPE_VEC3, m[2])
	var default_floor: MeshInstance3D
	if which != "skynocube" and which != "bgcolor" and which != "grazing" and which != "tailgate" and which != "furnace" and which != "helperdiscard":
		default_floor = _floor()
	match which:
		"lights_select":
			var rd := RenderingServer.get_rendering_device()
			# Look up the feature by name so --raster also works in builds without the constant.
			if rt_enabled and (rd == null or not env.get("pathtracing_enabled") or
					not rd.has_feature(ClassDB.class_get_integer_constant("RenderingDevice", "SUPPORTS_RAYTRACING_PIPELINE"))):
				set_process(false)
				print("LIGHTS_SELECT CHECK FAIL missing ray tracing pipeline support")
				get_tree().quit(1)
				return
			want = maxi(want, 8) # Leave four frames for the sun alone and two for each phase.
			env.set("pathtracing_samples_per_pixel", 1)
			env.set("pathtracing_max_bounces", 2)
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color.BLACK
			env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			sun.rotation_degrees = Vector3(-90, 0, 0)
			sun.light_energy = 1.0
			cam.position = Vector3(0, 6, 0)
			cam.rotation_degrees = Vector3(-90, 0, 0)
			cam.fov = 60.0
			var matte := StandardMaterial3D.new()
			matte.albedo_color = Color(0.5, 0.5, 0.5)
			matte.roughness = 1.0
			matte.metallic_specular = 0.0
			default_floor.material_override = matte
		"normalbuf":
			# The normal-roughness buffer the raster's depth pre-pass writes, which screen-space shaders
			# (hint_normal_roughness_texture) and compositor effects read: shown by the normal-buffer debug view.
			# Traced it must show the sphere and box in view-space normals as the raster does, not black.
			var m := StandardMaterial3D.new()
			m.roughness = 0.5
			var s := MeshInstance3D.new()
			s.mesh = SphereMesh.new()
			s.position = Vector3(-0.8, 0.5, 0)
			s.material_override = m
			add_child(s)
			_box(Vector3(0.8, 0.5, 0), m)
			get_viewport().debug_draw = Viewport.DEBUG_DRAW_NORMAL_BUFFER
			probes = [Vector2(0.38, 0.55), Vector2(0.62, 0.55)]
		"ortho":
			# An orthogonal camera looking down at boxes at three heights over the floor: all three the same size
			# on screen (no perspective), as the raster draws them; --rr and --sr keep them sharp and still.
			cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			cam.size = 5.0
			cam.position = Vector3(2.0, 6.0, 2.0)
			cam.look_at(Vector3.ZERO)
			for i in 3:
				var m := StandardMaterial3D.new()
				m.albedo_color = [Color(0.8, 0.2, 0.2), Color(0.2, 0.8, 0.2), Color(0.2, 0.2, 0.8)][i]
				var b := _box(Vector3(i * 1.4 - 1.4, 0.5 + i * 0.8, 0), m)
				b.scale = Vector3(1.0, 1.0 + i * 1.6, 1.0)
		"skin":
			# A skinned column (two bones, the upper bending to and fro about z, 60 degrees each way) beside a still
			# box: traced, the column bends as the raster draws it, casts its bent shadow, and with --mv its upper half
			# carries motion while the box and floor stay black; with --rr it should not smear.
			var box := BoxMesh.new()
			box.size = Vector3(0.4, 2.0, 0.4)
			box.subdivide_height = 24
			var arr := box.get_mesh_arrays()
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones := PackedInt32Array()
			var weights := PackedFloat32Array()
			for v in verts:
				var w1 := clampf((v.y + 0.2) / 0.4, 0.0, 1.0)   # the joint at the middle, blended over 0.4 m
				bones.append_array([0, 1, 0, 0])
				weights.append_array([1.0 - w1, w1, 0.0, 0.0])
			arr[Mesh.ARRAY_BONES] = bones
			arr[Mesh.ARRAY_WEIGHTS] = weights
			var am := ArrayMesh.new()
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var skel := Skeleton3D.new()
			skel.name = "Skel"
			skel.position = Vector3(-0.6, 1.0, 0)
			add_child(skel)
			skel.add_bone("root")
			skel.add_bone("upper")
			skel.set_bone_parent(1, 0)
			skel.set_bone_rest(0, Transform3D.IDENTITY)
			skel.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0, 0.0, 0)))
			skel.reset_bone_poses()
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color(0.9, 0.5, 0.1)
			var col := MeshInstance3D.new()
			col.mesh = am
			col.material_override = mat
			skel.add_child(col)
			col.skeleton = NodePath("..")
			col.skin = skel.create_skin_from_rest_transforms()
			skin_skel = skel
			var bm := StandardMaterial3D.new()
			bm.albedo_color = Color(0.3, 0.4, 0.8)
			_box(Vector3(1.0, 0.5, 0), bm)
			probes = [Vector2(0.4, 0.3), Vector2(0.6, 0.5)]
		"furnace":
			# A closed world of radiance 1 (a white background colour, energy 1), no lights, linear output: whatever a
			# sphere reflects can be at most 1. The spheres, left to right, top row: white Lambertian with no specular
			# (exactly 1: the calibration), white plastic (albedo 1, specular 0.5, roughness 0.5), a white mirror metal,
			# a white rough metal (roughness 0.6); bottom row: a white metal under a full clear coat, the truck's
			# charcoal paint (well under 1), clear glass (exactly 1: nothing is absorbed), a white rough plastic under
			# a clear coat. Prints each sphere's mean and its brightest pixel, averaged over --accum frames.
			get_viewport().use_hdr_2d = true
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color(1, 1, 1)
			env.background_energy_multiplier = 1.0
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			env.set("pathtracing_max_bounces", 8)
			sun.visible = false
			cam.position = Vector3(0, 0, 7.5)
			cam.rotation = Vector3.ZERO
			cam.fov = 40.0
			var mats: Array[Material] = []
			var labels := ["lambert", "plastic", "mirror", "roughmetal", "coatmetal", "truckpaint", "glass", "coatplastic"]
			var lam := StandardMaterial3D.new()
			lam.metallic_specular = 0.0
			lam.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT   # the default, Burley, is not energy-conserving
			lam.roughness = 1.0
			mats.append(lam)
			var pl := StandardMaterial3D.new()
			pl.roughness = 0.5
			mats.append(pl)
			var mi := StandardMaterial3D.new()
			mi.metallic = 1.0
			mi.roughness = 0.0
			mats.append(mi)
			var rm := StandardMaterial3D.new()
			rm.metallic = 1.0
			rm.roughness = 0.6
			mats.append(rm)
			var cmt := StandardMaterial3D.new()
			cmt.metallic = 1.0
			cmt.roughness = 0.3
			cmt.clearcoat_enabled = true
			cmt.clearcoat = 1.0
			cmt.clearcoat_roughness = 0.1
			mats.append(cmt)
			var tp := StandardMaterial3D.new()
			tp.albedo_color = Color(0.105, 0.112, 0.118).linear_to_srgb()
			tp.metallic = 0.72
			tp.roughness = 0.26
			tp.clearcoat_enabled = true
			tp.clearcoat = 0.42
			tp.clearcoat_roughness = 0.2
			mats.append(tp)
			var gsh := Shader.new()
			gsh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 0;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var gm := ShaderMaterial.new()
			gm.shader = gsh
			gm.set_shader_parameter("rt_medium", 1)
			mats.append(gm)
			var cpl := StandardMaterial3D.new()
			cpl.roughness = 0.7
			cpl.clearcoat_enabled = true
			cpl.clearcoat = 1.0
			cpl.clearcoat_roughness = 0.1
			mats.append(cpl)
			for i in mats.size():
				var s := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radial_segments = 96
				sm.rings = 48
				s.mesh = sm
				s.position = Vector3((i % 4) * 1.3 - 1.95, 0.7 if i < 4 else -0.7, 0)
				s.material_override = mats[i]
				add_child(s)
				furnace.append({"label": labels[i], "centre": s.position})
			furnace_cam = cam
		"emissive":
			env.sky.sky_material.energy_multiplier = 0.05
			sun.light_energy = 0.05
			for i in 3:
				var m := StandardMaterial3D.new()
				m.albedo_color = Color(0.05, 0.05, 0.05)
				m.emission_enabled = true
				m.emission = Color(1.0, 0.5, 0.2)
				m.emission_energy_multiplier = [1.0, 4.0, 16.0][i]
				_box(Vector3(i * 2.0 - 2.0, 0.5, 0), m)
			probes = [Vector2(0.27, 0.55), Vector2(0.5, 0.55), Vector2(0.73, 0.55)]
		"skynocube":
			env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			cam.position = Vector3(0, 1, 0)
			cam.rotation_degrees = Vector3(10, 0, 0)
			probes = [Vector2(0.5, 0.05), Vector2(0.5, 0.5), Vector2(0.5, 0.95)]
		"bgcolor":
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color(0.2, 0.4, 0.8)
			var m := StandardMaterial3D.new()
			_box(Vector3(0, 0.5, 0), m)
			probes = [Vector2(0.1, 0.1), Vector2(0.9, 0.9), Vector2(0.5, 0.55)]
		"castshadow":
			sun.rotation_degrees = Vector3(-90, 0, 0)
			var m := StandardMaterial3D.new()
			var left := _box(Vector3(-2.2, 1.2, 0), m)
			left.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var mid := _box(Vector3(0, 1.2, 0), m)
			mid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			_box(Vector3(2.2, 1.2, 0), m)
		"triplanar":
			var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 8) + (y / 8)) % 2 == 0 else Color(0.8, 0.1, 0.1))
			var m := StandardMaterial3D.new()
			m.albedo_texture = ImageTexture.create_from_image(img)
			m.uv1_triplanar = true
			m.uv1_scale = Vector3(2, 2, 2)
			_box(Vector3(-1.2, 0.5, 0), m)
			var s := MeshInstance3D.new()
			s.mesh = SphereMesh.new()
			s.position = Vector3(1.2, 0.5, 0)
			s.material_override = m
			add_child(s)
		"overlay":
			ProjectSettings.set_setting("rendering/pathtracing/raster_overlay_layers", 2)
			var wall_img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					wall_img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 8) + (y / 8)) % 2 == 0 else Color(0.1, 0.2, 0.8))
			var wall_m := StandardMaterial3D.new()
			wall_m.albedo_texture = ImageTexture.create_from_image(wall_img)
			var wall := _box(Vector3(0, 1.5, -2.5), wall_m)
			wall.scale = Vector3(8, 3, 0.1)
			var box_m := StandardMaterial3D.new()
			box_m.albedo_color = Color(0.8, 0.8, 0.8)
			_box(Vector3(0, 0.5, 0), box_m)
			var gsh := Shader.new()
			gsh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 0;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var gm := ShaderMaterial.new()
			gm.shader = gsh
			gm.set_shader_parameter("rt_medium", 1)
			var pane := _box(Vector3(1.8, 0.8, 1.0), gm)
			pane.scale = Vector3(1.2, 1.2, 0.2)
			var unlit := StandardMaterial3D.new()
			unlit.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			unlit.albedo_color = Color(1.0, 0.45, 0.05)
			var lit := StandardMaterial3D.new()
			lit.albedo_color = Color(1.0, 0.45, 0.05)
			var spots := [Vector3(0, 0.6, 1.0), Vector3(0, 0.6, -1.0), Vector3(1.8, 0.7, 0.0), Vector3(-1.8, 0.5, 0.0)]
			for i in spots.size():
				var s := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = 0.15
				sm.height = 0.3
				s.mesh = sm
				s.position = spots[i]
				s.material_override = lit if i == 3 else unlit
				s.layers = 2
				add_child(s)
			for r in [[Vector3(-0.9, 1.0, 0.5), Vector3.ZERO], [Vector3(0, 0.5, -0.8), Vector3(0, 0, 90)]]:
				var rod := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.006
				cm.bottom_radius = 0.006
				cm.height = 3.0
				rod.mesh = cm
				rod.position = r[0]
				rod.rotation_degrees = r[1]
				rod.material_override = unlit
				rod.layers = 2
				add_child(rod)
			cam.position = Vector3(0, 1.6, 4.0)
			cam.look_at(Vector3(0, 0.6, 0))
			var vs := get_viewport().get_visible_rect().size
			for pt in spots:
				probes.append(cam.unproject_position(pt) / vs)
		"slab":
			var wall_img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					wall_img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 4) + (y / 4)) % 2 == 0 else Color(0.1, 0.2, 0.8))
			var wall_m := StandardMaterial3D.new()
			wall_m.albedo_texture = ImageTexture.create_from_image(wall_img)
			var wall := _box(Vector3(0, 1.5, -1.5), wall_m)
			wall.scale = Vector3(8, 3, 0.1)
			RenderingServer.global_shader_parameter_add("rt_medium_6_index_of_refraction", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.5)
			RenderingServer.global_shader_parameter_add("rt_medium_6_absorption_per_m", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(8.0, 1.0, 4.0))
			var ssh := Shader.new()
			ssh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_slab_medium = 0;\nuniform float rt_slab_thickness_m = 0.0;\nuniform bool rt_slab_shifts_ray = true;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var sm := ShaderMaterial.new()
			sm.shader = ssh
			sm.set_shader_parameter("rt_slab_medium", 6)
			sm.set_shader_parameter("rt_slab_thickness_m", 0.1)
			sm.set_shader_parameter("rt_slab_shifts_ray", not args.has("--noshift"))
			var quad := MeshInstance3D.new()
			var qm := QuadMesh.new()
			qm.size = Vector2(1.6, 1.6)
			quad.mesh = qm
			quad.position = Vector3(-1.1, 1.0, 0.8)
			quad.rotation_degrees = Vector3(0, 40, 0)
			quad.material_override = sm
			add_child(quad)
			var bsh := Shader.new()
			bsh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 0;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var bm := ShaderMaterial.new()
			bm.shader = bsh
			bm.set_shader_parameter("rt_medium", 6)
			var thick := _box(Vector3(1.1, 1.0, 0.8), bm)
			thick.scale = Vector3(1.6, 1.6, 0.1)
			thick.rotation_degrees = Vector3(0, -40, 0)
			cam.position = Vector3(0, 1.0, 4.5)
			cam.look_at(Vector3(0, 1.0, 0))
			probes = [Vector2(0.37, 0.5), Vector2(0.63, 0.5), Vector2(0.5, 0.1)]
		"panemove":
			var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 8) + (y / 8)) % 2 == 0 else Color(0.1, 0.2, 0.8))
			var wall_m := StandardMaterial3D.new()
			wall_m.albedo_texture = ImageTexture.create_from_image(img)
			var wall := MeshInstance3D.new()
			var wm := BoxMesh.new()
			wm.size = Vector3(6, 3, 0.1)
			wall.mesh = wm
			wall.position = Vector3(0, 1.5, -2.0)
			wall.material_override = wall_m
			add_child(wall)
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 0;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var gm := ShaderMaterial.new()
			gm.shader = sh
			gm.set_shader_parameter("rt_medium", 1)
			var slab := MeshInstance3D.new()
			var sm := BoxMesh.new()
			sm.size = Vector3(2.0, 1.8, 0.3)
			slab.mesh = sm
			slab.position = Vector3(0, 1.1, 1.2)
			var angle := 55.0
			for a in args:
				if a.begins_with("--pane-angle="): angle = float(a.substr(13))
			slab.rotation_degrees = Vector3(0, angle, 0)
			slab.material_override = gm
			add_child(slab)
			if not args.has("--still"):
				moving_cam = cam
			probes = [Vector2(0.5, 0.45), Vector2(0.15, 0.3)]
		"water":
			RenderingServer.global_shader_parameter_add("rt_medium_5_index_of_refraction", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.33)
			RenderingServer.global_shader_parameter_add("rt_medium_5_absorption_per_m", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.9, 0.2, 0.08))
			var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					img.set_pixel(x, y, Color(0.8, 0.8, 0.7) if ((x / 8) + (y / 8)) % 2 == 0 else Color(0.6, 0.15, 0.1))
			var tile_m := StandardMaterial3D.new()
			tile_m.albedo_texture = ImageTexture.create_from_image(img)
			var tile := _box(Vector3(0, 0.01, 0), tile_m)
			tile.scale = Vector3(4.0, 0.02, 3.0)
			var cube_m := StandardMaterial3D.new()
			cube_m.albedo_color = Color(0.9, 0.9, 0.9)
			var cube := _box(Vector3(0.6, 0.3, 0.2), cube_m)
			cube.scale = Vector3(0.6, 0.6, 0.6)
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 5;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var wm := ShaderMaterial.new()
			wm.shader = sh
			var water := _box(Vector3(0, 0.45, 0), wm)
			water.scale = Vector3(4.0, 0.9, 3.0)
			if args.has("--caustics"):
				# 32 x 32 texels across x and z, 4 slices up y for the one light: bands across x, 0.2 to 2.6
				var slices: Array[Image] = []
				for k in 4:
					var sl := Image.create(32, 32, false, Image.FORMAT_RF)
					for v in 32:
						for u in 32:
							sl.set_pixel(u, v, Color(1.4 + 1.2 * sin(u * 0.8), 0, 0))
					slices.append(sl)
				var vol := ImageTexture3D.new()
				vol.create(Image.FORMAT_RF, 32, 32, 4, false, slices)
				RenderingServer.global_shader_parameter_add("rt_caustics_volume", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER3D, vol)
				RenderingServer.global_shader_parameter_add("rt_caustics_volume_min_m", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(-2.0, 0.0, -1.5))
				RenderingServer.global_shader_parameter_add("rt_caustics_volume_max_m", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(2.0, 0.9, 1.5))
				RenderingServer.global_shader_parameter_add("rt_caustics_slices_per_light", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 4.0)
				RenderingServer.global_shader_parameter_add("rt_caustics_light_0_position", RenderingServer.GLOBAL_VAR_TYPE_VEC3, sun.position)
			cam.position = Vector3(0, 2.6, 3.4)
			cam.look_at(Vector3(0, 0.2, 0))
			if args.has("--under"):
				RenderingServer.global_shader_parameter_add("rt_camera_medium", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 5.0)
				cam.position = Vector3(-1.5, 0.5, 1.2)
				cam.look_at(Vector3(0.6, 0.4, 0.2))
			probes = [Vector2(0.3, 0.6), Vector2(0.6, 0.5)]
		"coat":
			env.sky.sky_material.energy_multiplier = 0.3
			for i in 3:
				var sh := Shader.new()
				var body := "ALBEDO = vec3(0.5, 0.04, 0.03); ROUGHNESS = 0.6; "
				if i == 0:
					body += "CLEARCOAT = 1.0; CLEARCOAT_ROUGHNESS = 0.1; "
				if i == 2:
					body = "ALBEDO = vec3(0.9, 0.8, 0.7); ROUGHNESS = 0.5; SSS_STRENGTH = 1.0; SSS_TRANSMITTANCE_COLOR = vec4(1.0, 0.5, 0.2, 1.0); SSS_TRANSMITTANCE_DEPTH = 0.05; "
				sh.code = "shader_type spatial;\nvoid fragment() { " + body + "}\n"
				var m := ShaderMaterial.new()
				m.shader = sh
				var ball := MeshInstance3D.new()
				ball.mesh = SphereMesh.new()
				ball.position = Vector3(i * 1.6 - 1.6, 0.6, 0.5)
				ball.scale = Vector3(1.2, 1.2, 1.2)
				ball.material_override = m
				add_child(ball)
			var back := OmniLight3D.new()
			back.position = Vector3(1.6, 0.9, -0.5)
			back.light_energy = 3.0
			back.omni_range = 4.0
			add_child(back)
			probes = [Vector2(0.27, 0.6), Vector2(0.5, 0.6), Vector2(0.73, 0.6)]
		"paint":
			for i in 3:
				var m := StandardMaterial3D.new()
				m.albedo_color = Color(0.105, 0.112, 0.118).linear_to_srgb()
				m.metallic = 0.0 if i == 2 else 0.72
				m.roughness = 0.26
				if i == 0:
					m.clearcoat_enabled = true
					m.clearcoat = 1.0
					m.clearcoat_roughness = 0.2
				var b := _box(Vector3(i * 1.6 - 1.6, 1.0, 1.0), m)
				b.scale = Vector3(1.4, 1.4, 0.2)
			probes = [Vector2(0.27, 0.5), Vector2(0.5, 0.5), Vector2(0.73, 0.5)]
		"grazing":
			var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
			var rng := RandomNumberGenerator.new()
			rng.seed = 7
			for y in 256:
				for x in 256:
					var v := 0.95 if rng.randf() < 0.04 else rng.randf_range(0.15, 0.3)
					img.set_pixel(x, y, Color(v, v * 0.95, v * 0.9))
			img.generate_mipmaps()
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nuniform sampler2D speckle : source_color, filter_linear_mipmap_anisotropic;\nvoid fragment() { ALBEDO = texture(speckle, UV * 60.0).rgb; ROUGHNESS = 0.9; }\n"
			var m := ShaderMaterial.new()
			m.shader = sh
			m.set_shader_parameter("speckle", ImageTexture.create_from_image(img))
			var plane := PlaneMesh.new()
			plane.size = Vector2(40, 40)
			var ground := MeshInstance3D.new()
			ground.mesh = plane
			ground.material_override = m
			add_child(ground)
			cam.position = Vector3(0, 1.2, 18)
			cam.look_at(Vector3(0, 0, 0))
			measure = true
		"emissivetex":
			env.sky.sky_material.energy_multiplier = 0.05
			sun.light_energy = 0.05
			var img := Image.create(128, 128, false, Image.FORMAT_RGB8)
			for y in 128:
				for x in 128:
					var on := (x / 4) % 2 == 0 or (y % 32) < 2
					img.set_pixel(x, y, Color(1.0, 0.6, 0.2) if on else Color(0.05, 0.03, 0.01))
			img.generate_mipmaps()
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.05, 0.05, 0.05)
			m.emission_enabled = true
			m.emission_texture = ImageTexture.create_from_image(img)
			m.emission_energy_multiplier = 4.0
			var b := _box(Vector3(0, 1.0, 1.0), m)
			b.scale = Vector3(3.0, 1.6, 0.1)
			pattern = true
		"tailgate":
			get_viewport().use_hdr_2d = true
			var fm := StandardMaterial3D.new()
			fm.albedo_color = Color(0.25, 0.22, 0.18)
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.105, 0.112, 0.118).linear_to_srgb()
			m.metallic = 0.72
			m.roughness = 0.26
			m.clearcoat_enabled = true
			m.clearcoat = 0.42
			m.clearcoat_roughness = 0.2
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			var b := _box(Vector3(0, 0.9, 0), m)
			b.scale = Vector3(1.6, 0.6, 0.05)
			if args.has("--bumper"):
				# the truck's chrome step bumper below and behind the tailgate (glTF "Chrome": 0.65 0.68 0.70, metallic 1,
				# roughness 0.19), the sun from behind the camera so its top throws the sun forward onto the panel
				var cm := StandardMaterial3D.new()
				cm.albedo_color = Color(0.65, 0.68, 0.70).linear_to_srgb()
				cm.metallic = 1.0
				cm.roughness = 0.19
				var bump := _box(Vector3(0, 0.5, 0.3), cm)
				bump.scale = Vector3(1.8, 0.2, 0.4)
			sun.rotation_degrees = Vector3(-35, 20, 0) if args.has("--bumper") else Vector3(-45, -60, 0)
			cam.position = Vector3(0, 3.0, 4.5)
			cam.look_at(Vector3(0, 0.9, 0))
			patch = Rect2(0.44, 0.44, 0.12, 0.08)
			_floor()
			(get_children().back() as MeshInstance3D).material_override = fm
			for a in args:
				if a.begins_with("--floor-albedo="):
					# --floor-albedo=<v>: the floor in a custom shader returning ALBEDO v (grey): over 1 the raster
					# draws it brighter, but light bounced off it onto the panel must be no more than at 1
					var fsh := Shader.new()
					fsh.code = "shader_type spatial;\nuniform float v = 1.0;\nvoid fragment() { ALBEDO = vec3(v); ROUGHNESS = 1.0; }\n"
					var fsm := ShaderMaterial.new()
					fsm.shader = fsh
					fsm.set_shader_parameter("v", float(a.substr(15)))
					(get_children().back() as MeshInstance3D).material_override = fsm
					# and the panel matte grey, so it shows only the light it receives (a coat would mirror the floor)
					m.metallic = 0.0
					m.roughness = 1.0
					m.clearcoat_enabled = false
					m.albedo_color = Color(0.2, 0.2, 0.2).linear_to_srgb()
					patch = Rect2(0.46, 0.48, 0.08, 0.04)   # inside the panel, clear of the floor round it
		"fluor":
			env.sky.sky_material.energy_multiplier = 0.02
			sun.light_energy = 0.0
			for i in 3:
				var sh := Shader.new()
				var f: String = ["FLUORESCENCE = vec3(0.0, 0.8, 0.0); ", "FLUORESCENCE = vec3(0.0, 0.0, 0.8); ", ""][i]
				sh.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.3); ROUGHNESS = 0.7; " + f + "}\n"
				var m := ShaderMaterial.new()
				m.shader = sh
				var ball := MeshInstance3D.new()
				ball.mesh = SphereMesh.new()
				ball.position = Vector3(i * 1.6 - 1.6, 0.6, 0.5)
				ball.scale = Vector3(1.2, 1.2, 1.2)
				ball.material_override = m
				add_child(ball)
			var lamp := OmniLight3D.new()
			lamp.position = Vector3(0, 2.2, 2.0)
			lamp.light_color = Color(0.1, 0.2, 1.0)
			lamp.light_energy = 4.0
			lamp.omni_range = 8.0
			lamp.set("light_violet_energy", 2.0)
			add_child(lamp)
			probes = [Vector2(0.27, 0.6), Vector2(0.5, 0.6), Vector2(0.73, 0.6)]
		"fluorderiv":
			# Two shaders alike but for one call. A material that takes a derivative is run three times on a primary
			# hit (the pixel to the right, the pixel below, the hit); the first two write FLUORESCENCE on the columns
			# next to the odd ones, and that must be gone when the hit's own run does not write it.
			env.sky.sky_material.energy_multiplier = 0.02
			sun.light_energy = 0.0
			for i in 2:
				var sh := Shader.new()
				var r: String = ["clamp(0.7 + fwidth(UV.x), 0.0, 1.0)", "0.7"][i]
				sh.code = ("shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.3); ROUGHNESS = " + r + "; "
					+ "if (mod(floor(FRAGCOORD.x), 2.0) == 1.0) { FLUORESCENCE = vec3(0.0, 0.8, 0.0); } }\n")
				var m := ShaderMaterial.new()
				m.shader = sh
				var ball := MeshInstance3D.new()
				ball.mesh = SphereMesh.new()
				ball.position = Vector3(i * 2.4 - 1.2, 0.6, 0.5)
				ball.scale = Vector3(1.2, 1.2, 1.2)
				ball.material_override = m
				add_child(ball)
				stripes.append(ball.position)
			var lamp := OmniLight3D.new()
			lamp.position = Vector3(0, 2.2, 2.0)
			lamp.light_color = Color(0.1, 0.2, 1.0)
			lamp.light_energy = 4.0
			lamp.omni_range = 8.0
			lamp.set("light_violet_energy", 2.0)
			add_child(lamp)
			stripes_cam = cam
			probes = [Vector2(0.424, 0.5), Vector2(0.576, 0.5)]
		"glass", "glassmove":
			var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				for x in 64:
					img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 8) + (y / 8)) % 2 == 0 else Color(0.1, 0.2, 0.8))
			var wall_m := StandardMaterial3D.new()
			wall_m.albedo_texture = ImageTexture.create_from_image(img)
			var wall := MeshInstance3D.new()
			var wm := BoxMesh.new()
			wm.size = Vector3(4, 2.5, 0.1)
			wall.mesh = wm
			wall.position = Vector3(0, 1.25, -1.5)
			wall.material_override = wall_m
			add_child(wall)
			if which == "glassmove":
				moving_wall = wall
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 0;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var gm := ShaderMaterial.new()
			gm.shader = sh
			gm.set_shader_parameter("rt_medium", 1)
			var ball := MeshInstance3D.new()
			ball.mesh = SphereMesh.new()
			ball.position = Vector3(0, 0.9, 1.0)
			ball.scale = Vector3(1.4, 1.4, 1.4)
			ball.material_override = gm
			add_child(ball)
		"glassabs":
			# Left: a ball in medium 2 by the shader's default alone (uniform int rt_medium = 2; absorption (0.2, 1.5, 3.0) per
			# metre: an amber tint, read through the shader-default fallback). Right: a thick bar, absorption set on
			# the material (2.0, 0.6, 0.3), green-blue. Both cast tinted shadows on the floor under the sun; a
			# shadow ray summing exp() factors per crossing overflowed to NaN here (black or garbage shadows).
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 2;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; }\n"
			var ball_m := ShaderMaterial.new()
			ball_m.shader = sh
			var ball := MeshInstance3D.new()
			ball.mesh = SphereMesh.new()
			ball.position = Vector3(-1.1, 0.9, 0.5)
			ball.scale = Vector3(1.4, 1.4, 1.4)
			ball.material_override = ball_m
			add_child(ball)
			var bar_m := ShaderMaterial.new()
			bar_m.shader = sh
			bar_m.set_shader_parameter("rt_medium", 3)
			var bar := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.8, 1.6, 0.8)
			bar.mesh = bm
			bar.position = Vector3(1.2, 0.8, 0.3)
			bar.material_override = bar_m
			add_child(bar)
			# floor behind each, in their shadows (sun from -50 deg pitch, 30 deg yaw: shadows fall back and left)
			probes = [Vector2(0.38, 0.45), Vector2(0.62, 0.45), Vector2(0.30, 0.62), Vector2(0.55, 0.30), Vector2(0.15, 0.85)]
		"haze":
			# A box of medium 4 (IOR 1.0, scattering 0.35 per metre, no absorption, forward g 0.3) with an omni light
			# inside, in a dim world: traced, a glow of scattered light around the lamp fading toward the box's
			# walls, the floor lit through it; raster draws a dark box (it has no media).
			env.sky.sky_material.energy_multiplier = 0.05
			sun.light_energy = 0.05
			RenderingServer.global_shader_parameter_add("rt_medium_4_index_of_refraction", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
			RenderingServer.global_shader_parameter_add("rt_medium_4_scattering_per_m", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.35, 0.35, 0.35))
			RenderingServer.global_shader_parameter_add("rt_medium_4_scattering_anisotropy", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.3)
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode cull_disabled;\nuniform int rt_medium = 4;\nvoid fragment() { ALBEDO = vec3(0.0); ROUGHNESS = 0.0; SPECULAR = 0.0; }\n"
			var hm := ShaderMaterial.new()
			hm.shader = sh
			var box := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(4.0, 2.2, 3.0)
			box.mesh = bm
			box.position = Vector3(0, 1.13, -0.5)   # bottom face 3 cm over the floor, not in it
			box.material_override = hm
			add_child(box)
			var lamp := OmniLight3D.new()
			lamp.position = Vector3(0.6, 1.2, -0.5)
			lamp.omni_range = 6.0
			lamp.light_energy = 3.0
			lamp.shadow_enabled = true
			add_child(lamp)
		"vertex":
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nvarying float rest_y;\nvoid vertex() { rest_y = VERTEX.y; VERTEX.y += 0.4 * sin(VERTEX.x * 3.0); }\nvoid fragment() { ALBEDO = rest_y > 0.1 ? vec3(0.9, 0.1, 0.1) : (rest_y < -0.1 ? vec3(0.1, 0.1, 0.9) : vec3(0.2, 0.7, 0.3)); }\n"
			var m := ShaderMaterial.new()
			m.shader = sh
			var pm := PlaneMesh.new()
			pm.size = Vector2(4, 2)
			pm.subdivide_width = 64
			var p := MeshInstance3D.new()
			p.mesh = pm
			p.position = Vector3(0, 0.8, 0)
			p.material_override = m
			add_child(p)
		"helperdiscard":
			env.sky.sky_material.energy_multiplier = 0.02
			sun.light_energy = 0.0
			cam.position = Vector3(0, 0.95, 5.8)
			cam.look_at(Vector3(0, 0.95, 0))
			var bg_sh := Shader.new()
			bg_sh.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.0); EMISSION = vec3(0.0, 0.25, 0.95); }\n"
			var bg_m := ShaderMaterial.new()
			bg_m.shader = bg_sh
			var bg_qm := QuadMesh.new()
			bg_qm.size = Vector2(12.0, 7.0)
			var bg := MeshInstance3D.new()
			bg.mesh = bg_qm
			bg.position = Vector3(0, 0.95, -0.5)
			bg.material_override = bg_m
			add_child(bg)
			# PT enforces GLSL 4.60 §6.1.1 left-to-right inout value capture (3), while embedded glslang
			# (thirdparty/glslang/SPIRV/GlslangToSpv.cpp) defers EvqInOut load past later arguments (8).
			var expect_ok3 := 8 if OS.get_cmdline_user_args().has("--raster") else 3
			var shader_codes := [
				# 0. void helper followed by statements overwriting EMISSION and ALPHA
				"shader_type spatial;\nvoid helper_discard(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\thelper_discard(UV);\n\tEMISSION = vec3(0.95, 0.15, 0.05);\n\tALPHA = 1.0;\n}\n",
				# 1. nested helpers (outer -> inner -> discard)
				"shader_type spatial;\nvoid inner_discard(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n}\nvoid outer_discard(vec2 uv, inout vec3 out_col) {\n\tinner_discard(uv);\n\tout_col = vec3(0.95, 0.15, 0.05);\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tvec3 c = vec3(0.0);\n\touter_discard(UV, c);\n\tEMISSION = c;\n\tALPHA = 1.0;\n}\n",
				# 2. non-void helpers + conditional discard expression
				"shader_type spatial;\nbool keep_or_discard(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\treturn true;\n}\nvec3 color_or_discard(vec2 uv) {\n\tif (!keep_or_discard(uv)) { return vec3(0.0); }\n\treturn vec3(0.95, 0.15, 0.05);\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tif (keep_or_discard(UV)) {\n\t\tEMISSION = color_or_discard(UV);\n\t}\n}\n",
				# 3. blend_premul_alpha + depth_draw_always calling discard in a helper
				"shader_type spatial;\nrender_mode blend_premul_alpha, depth_draw_always;\nvoid helper_discard(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\thelper_discard(UV);\n\tEMISSION = vec3(0.95, 0.15, 0.05);\n\tALPHA = 1.0;\n}\n",
				# 4. short-circuit && / || expression guard
				"shader_type spatial;\nbool keep_or_discard(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\treturn true;\n}\nbool paint(vec2 uv, inout vec3 col) {\n\tif (keep_or_discard(uv)) { col = vec3(0.95, 0.15, 0.05); return true; }\n\treturn false;\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tvec3 col = vec3(0.0);\n\tif (!(!keep_or_discard(UV) && paint(UV, col)) && paint(UV, col)) {\n\t\tEMISSION = col;\n\t}\n}\n",
				# 5. struct-returning helper (zero-initialized _rt_dret) + return expression
				"shader_type spatial;\nstruct HitRes { vec3 col; float alpha; };\nHitRes eval_hit(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\tHitRes r;\n\tr.col = vec3(0.95, 0.15, 0.05);\n\tr.alpha = 1.0;\n\treturn r;\n}\nvec3 color_via_ret(vec2 uv) {\n\treturn eval_hit(uv).col;\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tHitRes hr = eval_hit(UV);\n\tEMISSION = color_via_ret(UV);\n\tALPHA = hr.alpha;\n}\n",
				# 6. for loop with comma update + continue + discard in update expression
				"shader_type spatial;\nfloat step_discard(vec2 uv, int idx) {\n\tif (idx > 0 && uv.x > 0.5) { discard; }\n\treturn 1.0;\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tvec3 c = vec3(0.0);\n\tfor (int i = 0; i < 2; i++, step_discard(UV, i), c = vec3(0.95, 0.15, 0.05)) {\n\t\tif (i == 0) { continue; }\n\t}\n\tEMISSION = c;\n\tALPHA = 1.0;\n}\n",
				# 7. multi-declarator + ternary ?: + fwidth derivative-dependent discard
				"shader_type spatial;\nfloat keep_left(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\treturn 1.0;\n}\nfloat drop_deriv(vec2 uv, float d) {\n\tif (uv.x > 0.5 && d >= 0.0) { discard; }\n\treturn 1.0;\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tfloat d = length(fwidth(UV));\n\tfloat k = 0.0, w = (UV.x < 0.5) ? keep_left(UV) : drop_deriv(UV, d);\n\tEMISSION = vec3(0.95, 0.15, 0.05) * (w + k);\n\tALPHA = w;\n}\n",
				# 8. argument evaluation order across discard-hoisted call + inout indexed/copy-in capture + member increment
				"shader_type spatial;\nint inc_val(int x, inout int st) {\n\tst += 1;\n\treturn x;\n}\nint guarded_uv(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\treturn 1;\n}\nint read_guarded(vec2 uv, int st) {\n\tif (uv.x > 0.5) { discard; }\n\treturn st;\n}\nint combine_vals(int a, int b) {\n\treturn (a == 1 && b == 1) ? 1 : 0;\n}\nvoid write_slot(inout int dst, int val) {\n\tdst = val;\n}\nint bump_and_guard(vec2 uv, inout int idx) {\n\tidx += 1;\n\tif (uv.x > 0.5) { discard; }\n\treturn 1;\n}\nvoid add_old(inout int dst, int delta) {\n\tdst += delta;\n}\nint bump_guard_val(inout int v, vec2 uv) {\n\tv = 7;\n\tif (uv.x > 0.5) { discard; }\n\treturn 1;\n}\nvoid record_val(inout int dst, int a, int b) {\n\tdst = a * 10 + b;\n}\nstruct Box {\n\tint values[2];\n};\nint guarded_zero(vec2 uv) {\n\tif (uv.x > 0.5) { discard; }\n\treturn 0;\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tint st = 0;\n\tint ok1 = combine_vals(inc_val(guarded_uv(UV), st), read_guarded(UV, st));\n\tint arr[2];\n\tarr[0] = 0;\n\tarr[1] = 0;\n\tint idx = 0;\n\twrite_slot(arr[idx], bump_and_guard(UV, idx));\n\tint ok2 = (arr[0] == 1 && arr[1] == 0 && idx == 1) ? 1 : 0;\n\tint n = 2;\n\tadd_old(n, bump_guard_val(n, UV));\n\t" + ("int ok3 = (n == %d) ? 1 : 0;" % expect_ok3) + "\n\tBox bx;\n\tbx.values[0] = 4;\n\tbx.values[1] = 9;\n\tbx.values[guarded_zero(UV)]++;\n\t++bx.values[guarded_zero(UV)];\n\tint ok4 = (bx.values[0] == 6 && bx.values[1] == 9) ? 1 : 0;\n\tint st2 = 0;\n\tint rec = 0;\n\trecord_val(rec, inc_val(guarded_uv(UV), st2), st2);\n\tint ok5 = (rec == 11 && st2 == 1) ? 1 : 0;\n\tif (ok1 == 1 && ok2 == 1 && ok3 == 1 && ok4 == 1 && ok5 == 1) {\n\t\tEMISSION = vec3(0.95, 0.15, 0.05);\n\t} else {\n\t\tEMISSION = vec3(0.0, 0.95, 0.0);\n\t}\n\tALPHA = 1.0;\n}\n",
				# 9. primary fwidth discard + scissor-only rejection + coplanar opaque quad test
				"shader_type spatial;\nvoid deriv_discard(vec2 uv) {\n\tfloat fw = fwidth(uv.x);\n\tif (fw < 0.0001) { discard; }\n}\nvoid fragment() {\n\tALBEDO = vec3(0.0);\n\tderiv_discard(UV);\n\tEMISSION = vec3(0.95, 0.15, 0.05);\n\tALPHA = (UV.x < 0.5 && fwidth(UV.x) > 0.0001) ? 0.8 : 0.2;\n\tALPHA_SCISSOR_THRESHOLD = 0.5;\n}\n",
			]
			for i in shader_codes.size():
				var sh := Shader.new()
				sh.code = shader_codes[i]
				var m := ShaderMaterial.new()
				m.shader = sh
				var qm := QuadMesh.new()
				qm.size = Vector2(1.05, 1.1)
				var q := MeshInstance3D.new()
				q.mesh = qm
				var col := i % 5
				var row := i / 5
				q.position = Vector3(col * 1.3 - 2.6, 1.65 - row * 1.4, 0.0)
				q.material_override = m
				add_child(q)
				helperdiscard_quads.append(q.position)
			var q9_pos: Vector3 = helperdiscard_quads[9]
			var q9_coplanar_sh := Shader.new()
			q9_coplanar_sh.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.0); EMISSION = vec3(0.0, 0.25, 0.95); }\n"
			var q9_coplanar_m := ShaderMaterial.new()
			q9_coplanar_m.shader = q9_coplanar_sh
			var q9_coplanar_qm := QuadMesh.new()
			q9_coplanar_qm.size = Vector2(0.525, 1.1)
			var q9_coplanar := MeshInstance3D.new()
			q9_coplanar.mesh = q9_coplanar_qm
			q9_coplanar.position = q9_pos + Vector3(0.2625, 0.0, 0.0)
			q9_coplanar.material_override = q9_coplanar_m
			add_child(q9_coplanar)
			var q9_green_sh := Shader.new()
			q9_green_sh.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.0); EMISSION = vec3(0.0, 0.95, 0.0); }\n"
			var q9_green_m := ShaderMaterial.new()
			q9_green_m.shader = q9_green_sh
			var q9_green_qm := QuadMesh.new()
			q9_green_qm.size = Vector2(0.95, 1.0)
			var q9_green := MeshInstance3D.new()
			q9_green.mesh = q9_green_qm
			q9_green.position = q9_pos + Vector3(0.0, 0.0, -0.05)
			q9_green.material_override = q9_green_m
			add_child(q9_green)
			helperdiscard_cam = cam

func _floor() -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	add_child(ground)
	return ground

func _box(p: Vector3, m: Material) -> MeshInstance3D:
	var b := MeshInstance3D.new()
	b.mesh = BoxMesh.new()
	b.position = p
	b.material_override = m
	add_child(b)
	return b

func _lights_select_spot(pos: Vector3, color: Color, energy: float, angle: float) -> SpotLight3D:
	var spot := SpotLight3D.new()
	spot.position = pos
	spot.rotation_degrees = Vector3(-90, 0, 0)
	spot.light_color = color
	spot.light_energy = energy
	spot.spot_range = 10.0
	spot.spot_angle = angle
	spot.shadow_enabled = false
	add_child(spot)
	return spot

func _process(_d):
	frames += 1
	if which == "lights_select":
		if frames == want - 4:
			sun_only = get_viewport().get_texture().get_image()
			for x in [-0.555, 0.555]:
				_lights_select_spot(Vector3(x, 2.0, 0.0), Color.RED if x < 0.0 else Color.BLUE, 4.0, 35.0)
		elif frames == want - 2:
			two_spots = get_viewport().get_texture().get_image()
			var green_spot := _lights_select_spot(Vector3(-2.0, 2.0, 2.0), Color.GREEN, 4.0, 25.0)
			green_spot.light_size = 0.25
			var neg_spot := _lights_select_spot(Vector3(2.0, 2.0, 2.0), Color.WHITE, 3.0, 25.0)
			neg_spot.light_negative = true
	if moving_cam != null:
		moving_cam.position.x = sin(frames * 0.05) * 1.0
		moving_cam.look_at(Vector3(0, 0.8, 0))
	if moving_wall != null:
		moving_wall.position.x = sin(frames * 0.05) * 1.2
	if skin_skel != null and not OS.get_cmdline_user_args().has("--still"):
		skin_skel.set_bone_pose_rotation(1, Quaternion(Vector3(0, 0, 1), sin(frames * 0.05) * deg_to_rad(60.0)))
	if furnace_cam != null and frames > want - accum and frames <= want:
		_furnace_accumulate()
	if frames == want:
		if stripes_cam != null:
			_stripes_check(get_viewport().get_texture().get_image())
		if helperdiscard_cam != null:
			_helperdiscard_check(get_viewport().get_texture().get_image())
		if shot != "" or which == "lights_select":
			var img := get_viewport().get_texture().get_image()
			if shot != "":
				img.save_png(shot)
			if which == "lights_select":
				_lights_select_check(img)
				get_tree().quit(exit_code)
				return
			var out := "PT-CHECK " + which
			for pr in probes:
				var c := img.get_pixel(int(pr.x * img.get_width()), int(pr.y * img.get_height()))
				out += " (%.3f %.3f %.3f)" % [c.r, c.g, c.b]
			if patch.size.x > 0.0:
				var vals := PackedFloat32Array()
				var sum := Vector3.ZERO
				for y in range(int(patch.position.y * img.get_height()), int(patch.end.y * img.get_height())):
					for x in range(int(patch.position.x * img.get_width()), int(patch.end.x * img.get_width())):
						var c := img.get_pixel(x, y)
						sum += Vector3(c.r, c.g, c.b)
						vals.append((c.r + c.g + c.b) / 3.0)
				vals.sort()
				sum /= vals.size()
				out += " patch mean (%.4f %.4f %.4f) p99 %.3f" % [sum.x, sum.y, sum.z, vals[int(vals.size() * 0.99)]]
			if pattern:
				# a row across the panel's middle: the brighter half of its pixels over the darker half
				var row := PackedFloat32Array()
				var yy := int(img.get_height() * 0.5)
				for x in range(int(img.get_width() * 0.4), int(img.get_width() * 0.6)):
					var c := img.get_pixel(x, yy)
					row.append((c.r + c.g + c.b) / 3.0)
				row.sort()
				var lo := 0.0
				var hi := 0.0
				var half := row.size() / 2
				for i in half:
					lo += row[i]
					hi += row[row.size() - 1 - i]
				out += " contrast %.2f (bright %.3f dark %.3f)" % [hi / maxf(lo, 1e-4), hi / half, lo / half]
			if measure:
				# the lower half's middle: mean, and the share of glints (a pixel over 1.5 times the mean)
				var vals := PackedFloat32Array()
				for y in range(img.get_height() / 2, img.get_height()):
					for x in range(img.get_width() / 4, img.get_width() * 3 / 4):
						var c := img.get_pixel(x, y)
						vals.append((c.r + c.g + c.b) / 3.0)
				var sum := 0.0
				for v in vals:
					sum += v
				var mean := sum / vals.size()
				var glint := 0
				for v in vals:
					if v > mean * 1.5:
						glint += 1
				out += " glints %.4f mean %.3f" % [float(glint) / vals.size(), mean]
			if furnace_cam != null:
				out += _furnace_report(img)
			print(out)
		get_tree().quit(exit_code)

func _lights_select_check(img: Image):
	var cam := get_viewport().get_camera_3d()
	var scale := Vector2(img.get_size()) / get_viewport().get_visible_rect().size
	# All four spots are in range. Only their cones separate the patches.
	var outside := Vector2i(cam.unproject_position(Vector3(0, 0, -2.5)) * scale)
	var overlap := Vector2i(cam.unproject_position(Vector3.ZERO) * scale)
	var cull_green := Vector2i(cam.unproject_position(Vector3(-2.0, 0.0, 2.0)) * scale)
	var neg_patch := Vector2i(cam.unproject_position(Vector3(2.0, 0.0, 2.0)) * scale)
	var radius := maxi(1, int(img.get_height() * 0.025))
	var n := 0
	var dropouts_p1 := 0
	var dropouts_p2 := 0
	var error_sq_p1 := 0.0
	var error_sq_p2 := 0.0
	var min_sun := 1.0
	var min_red := 1.0
	var min_blue := 1.0
	var cull_min_green := 1.0
	var neg_max_delta := -INF
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var off := Vector2i(x, y)
			var p := outside + off
			var ref := sun_only.get_pixelv(p).get_luminance()
			var val1 := two_spots.get_pixelv(p).get_luminance()
			var val2 := img.get_pixelv(p).get_luminance()
			min_sun = minf(min_sun, ref)
			if val1 < ref * 0.5:
				dropouts_p1 += 1
			if val2 < ref * 0.5:
				dropouts_p2 += 1
			error_sq_p1 += (val1 - ref) * (val1 - ref)
			error_sq_p2 += (val2 - ref) * (val2 - ref)
			n += 1
			# A random choice of either spot can match the mean but loses one channel per pixel.
			p = overlap + off
			var gain := two_spots.get_pixelv(p) - sun_only.get_pixelv(p)
			min_red = minf(min_red, gain.r)
			min_blue = minf(min_blue, gain.b)
			p = cull_green + off
			var green_gain := img.get_pixelv(p) - sun_only.get_pixelv(p)
			cull_min_green = minf(cull_min_green, green_gain.g)
			p = neg_patch + off
			var neg_delta := img.get_pixelv(p).get_luminance() - sun_only.get_pixelv(p).get_luminance()
			neg_max_delta = maxf(neg_max_delta, neg_delta)
	# At 1 m off axis the centre misses the 25 degree cone, but part of the sphere is inside.
	# A single sampled direction can miss, so report the rim gain without requiring it per pixel.
	var rim := Vector2i(cam.unproject_position(Vector3(-3.0, 0.0, 2.0)) * scale)
	var rim_gain := img.get_pixelv(rim).g - sun_only.get_pixelv(rim).g
	var rmse_p1 := sqrt(error_sq_p1 / n)
	var rmse_p2 := sqrt(error_sq_p2 / n)
	var ok := (min_sun > 0.1 and dropouts_p1 == 0 and dropouts_p2 == 0 and rmse_p1 < 0.01 and rmse_p2 < 0.01
			and min_red > 0.05 and min_blue > 0.05 and cull_min_green > 0.05 and neg_max_delta < -0.1)
	print("PT-CHECK lights_select sun_min=%.4f (>0.1) dropouts=%d+%d/%d (=0) rmse=%.5f/%.5f (<0.01)" % [
			min_sun, dropouts_p1, dropouts_p2, n, rmse_p1, rmse_p2],
			" overlap_min_gain R=%.4f B=%.4f (>0.05) cull_min_G=%.4f (>0.05) neg_max_delta=%.4f (<-0.1) rim_G=%.4f" % [
			min_red, min_blue, cull_min_green, neg_max_delta, rim_gain])
	print("LIGHTS_SELECT CHECK ", "PASS" if ok else "FAIL")
	if not ok:
		exit_code = 1

# fluorderiv: over the middle of each sphere, the mean linear green of the even and of the odd pixel columns. The
# control (no derivative, one run) must glow on the odd columns; the sphere whose shader takes a derivative must
# show the same odd-to-even ratio, not the even columns lit by what its neighbour runs wrote.
func _stripes_check(img: Image):
	var args := OS.get_cmdline_user_args()
	var scale := float(img.get_width()) / get_viewport().get_visible_rect().size.x
	var ratio := PackedFloat32Array()
	var out := "PT-CHECK fluorderiv columns"
	for centre in stripes:
		var c2 := stripes_cam.unproject_position(centre) * scale
		var r := (stripes_cam.unproject_position(centre + Vector3(0.6, 0, 0)) * scale - c2).length() * 0.5
		var sum := [0.0, 0.0]
		var n := [0, 0]
		for y in range(int(c2.y - r), int(c2.y + r) + 1):
			for x in range(int(c2.x - r), int(c2.x + r) + 1):
				sum[x % 2] += img.get_pixel(x, y).srgb_to_linear().g
				n[x % 2] += 1
		var even: float = sum[0] / n[0]
		var odd: float = sum[1] / n[1]
		ratio.append(odd / maxf(even, 1e-5))
		out += " (even %.4f odd %.4f, odd/even %.2f)" % [even, odd, ratio[ratio.size() - 1]]
	print(out + " (derivative, control)")
	if args.has("--raster") or args.has("--sr") or args.has("--rr"):
		print("FLUORDERIV CHECK not applicable: it needs the traced picture at full size (no --raster, --sr, --rr)")
		return
	# 1.5: the control's odd columns clearly brighter than its even ones (two flat pictures must not pass);
	# 0.75: the derivative sphere striped as the control is, within the difference in how the lamp falls on the two
	var ok := ratio[1] >= 1.5 and ratio[0] >= ratio[1] * 0.75
	print("FLUORDERIV CHECK " + ("PASS" if ok else "FAIL"))
	if not ok:
		exit_code = 1

func _helperdiscard_check(img: Image):
	var scale := float(img.get_width()) / get_viewport().get_visible_rect().size.x
	var ok := true
	var out := "PT-CHECK helperdiscard"
	for i in helperdiscard_quads.size():
		var c := helperdiscard_quads[i]
		var pl := helperdiscard_cam.unproject_position(c + Vector3(-0.27, 0, 0)) * scale
		var pr := helperdiscard_cam.unproject_position(c + Vector3(0.27, 0, 0)) * scale
		var cl := img.get_pixel(int(pl.x), int(pl.y))
		var cr := img.get_pixel(int(pr.x), int(pr.y))
		out += " q%d[L(%.2f %.2f %.2f) R(%.2f %.2f %.2f)]" % [i, cl.r, cl.g, cl.b, cr.r, cr.g, cr.b]
		if cl.r < 0.5 or cl.b > 0.35 or cr.b < 0.5 or cr.r > 0.35:
			ok = false
	print(out)
	print("HELPERDISCARD CHECK " + ("PASS" if ok else "FAIL"))
	if not ok:
		exit_code = 1

# The pixels inside 0.85 of each furnace sphere's radius on screen, summed frame by frame.
func _furnace_accumulate():
	var img := get_viewport().get_texture().get_image()
	var scale := float(img.get_width()) / get_viewport().get_visible_rect().size.x
	for f in furnace:
		var centre: Vector3 = f["centre"]
		var c2 := furnace_cam.unproject_position(centre) * scale
		var r := (furnace_cam.unproject_position(centre + Vector3(0.5, 0, 0)) * scale - c2).length() * 0.85
		if not f.has("sum"):
			var px := PackedVector2Array()
			for y in range(int(c2.y - r), int(c2.y + r) + 1):
				for x in range(int(c2.x - r), int(c2.x + r) + 1):
					if Vector2(x, y).distance_to(c2) <= r:
						px.append(Vector2(x, y))
			f["px"] = px
			var sum := PackedFloat32Array()
			sum.resize(px.size())
			sum.fill(0.0)
			f["sum"] = sum
			f["n"] = 0
		var pxs: PackedVector2Array = f["px"]
		var s: PackedFloat32Array = f["sum"]
		for i in pxs.size():
			var c := img.get_pixelv(Vector2i(pxs[i]))
			s[i] += maxf(c.r, maxf(c.g, c.b))
		f["sum"] = s
		f["n"] = int(f["n"]) + 1

func _furnace_report(img: Image) -> String:
	var bg := img.get_pixel(4, 4)
	var out := " background %.3f;" % bg.r
	for f in furnace:
		var s: PackedFloat32Array = f["sum"]
		var n := float(f["n"])
		var total := 0.0
		var top := 0.0
		var at := Vector2.ZERO
		var pxs: PackedVector2Array = f["px"]
		for i in s.size():
			total += s[i] / n
			if s[i] / n > top:
				top = s[i] / n
				at = pxs[i]
		out += " %s mean %.3f max %.3f at %d,%d;" % [f["label"], total / s.size(), top, int(at.x), int(at.y)]
	return out + " (largest channel, %d frames)" % int(furnace[0]["n"])

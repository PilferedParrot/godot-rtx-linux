extends Node3D
# Small correctness cases for the path tracer, each against the rasterizer with --raster.
#   --case=emissive    three texture-less emissive boxes, energy 1, 4 and 16, in a dim world: three brightnesses.
#   --case=skynocube   sky background with ambient and reflection sources disabled: the sky keeps its gradient.
#   --case=bgcolor     Environment.BG_COLOR (blue) background: blue, not black.
#   --case=castshadow  two boxes over the floor, the left with cast_shadow off: only the right one shadows the floor.
#   --case=lights_select  one sample, two bounces. Compare the sun alone to the sun plus overlapping red and blue spots.
#   --case=triplanar   a box and a sphere with a checker in StandardMaterial3D triplanar mapping, scaled 2x.
#   --case=vertex      a plane whose vertex() bends it into a wave (captured geometry) and keeps the height it read
#                      in a varying: all green, as raster; red crests and blue troughs mean vertex() ran on the bent copy.
#   --case=vertex_mesh four captured meshes (non-indexed, compressed with an offset box, a blend shape at weight 1,
#                      render_mode world_vertex_coords) and
#   --case=vertex_mm   four captured MultiMeshes of three instances each (indexed with custom data and colors,
#                      non-indexed with colors, compressed with transforms only, and one with custom data that discards
#                      where the check fails, for any-hit): vertex() bends each, and a varying of the bent point in world
#                      space must land on the point being shaded, with a non-zero screen derivative; each instance's
#                      custom data and color, where it has them, must encode its own origin (INSTANCE_CUSTOM and
#                      INSTANCE_COLOR read at the right offsets of the right records). Green where all hold, red where not.
#   --case=vertex_mm_write two such MultiMeshes (custom data; transforms only) whose instance 0 record a PRE_OPAQUE
#                      CompositorEffect rewrites through multimesh_get_buffer_rd_rid every frame, alternating its
#                      origin by 3 m: after the capture read the records and before the trace. vertex() reads TIME,
#                      so every frame is captured again. The hit shaders must read the records the capture read; traced,
#                      instance 0 must show at one of its two places and at the other the frame before.
#   --case=vertex_mm_hold three such MultiMeshes (custom data and colors; colors; transforms only, reallocated with colors
#                      and custom data while held). From frame 20 the scheduler may update nothing
#                      (dynamic_blas_max_operations 0), so captures are held; at frame 22 instance 1 moves onto open floor
#                      with the custom data and color of its new origin, and the third MultiMesh's records change shape.
#                      Checked at frame 60: the held triangles with their own records (crests where they were, and the
#                      third MultiMesh without color or custom data). --release lifts the budget at frame 41 and checks
#                      at frame 70 instead: crests where instance 1 went, all records new. --raster has no hold and
#                      checks the new state at once.
#   --case=vertex_mesh_edit a blend shape grid at weight 1 and a grid skinned to one posed bone, beside a mesh, a compressed
#                      mesh and a MultiMesh of three, all captured. Held from frame 20 as above; at frame 22 the blend
#                      weight goes to 0, the bone to its rest, and surface_update_vertex_region mirrors the heights of the
#                      other grids. Held (frame 60) only the blend and skinned grids are checked: their skeleton and blend
#                      shape outputs were overwritten, and the held triangles must re-run vertex() from the positions they
#                      were drawn from (the edited grids are rebuilt, which the hold leaves to their static meshes).
#                      --release and --raster check every object at its new positions.
#   --case=vertex_mesh_preopaque every frame a PRE_OPAQUE CompositorEffect mirrors the heights of a mesh, a compressed
#                      mesh and a MultiMesh's mesh (mesh_surface_update_vertex_region) and the UVs of a grid and of a
#                      MultiMesh's grid whose vertex() bends by UV.x (mesh_surface_update_attribute_region), or puts
#                      them back (a crest pair of the grid must alternate over the last two frames): after the
#                      capture read them, before the trace. The trace must re-run vertex() from what the capture read.
#                      Traced only.
#   --case=vertex_particles frozen GPUParticles3D drawn with two passes of different meshes, green and blue where the
#                      check holds, each counted: each pass's capture re-runs vertex() from its own mesh. Traced, pass
#                      2's mesh is rewritten in PRE_OPAQUE every frame, as in vertex_mesh_preopaque.
# Each vertex case prints the green count at the other pose's crests (held against released), to show the crests it
# checks tell the poses apart; one of each either-or pair (an object edited every frame) must be green, traced.
# Frame --frames=<n> (default 60) prints the probe pixels; --shot=<png> also saves it; --hide=<n> hides checked object n
# (to see its checks fail). The vertex cases assert: each
# object's screen column must show enough green and under 1% red (the vertex case: red and blue), and a crest of
# each mesh and MultiMesh instance must be green (a whole object or instance lost), else exit code 1.
var frames := 0
var want := 60
var shot := ""
var which := "emissive"
var probes: Array[Vector2] = []
var sun_only: Image
var two_spots: Image
# Asserted cases: the objects checked, each in the screen columns its bounds cover, and the colour classes that fail it.
var checked: Array[GeometryInstance3D] = []
var spots: Array[Vector3] = [] # world points that must be green: a crest of each mesh and MultiMesh instance
var cam: Camera3D
var hide := -1
var min_green := 300
var bad_blue := false
var release := false # vertex_mm_hold: lift the hold again
var moved_spots: Array[Vector3] = []
var either_spots: Array = [] # pairs of world points: one of each pair must be green
var checked_channel: Array[int] = [] # per checked object: the channel of a pixel that passes (default green)
# Pairs of world points of which exactly one is green, and the other one the frame before: an edit that alternates
# every frame was rendered in both states.
var alternating_spots: Array = []
var alternating_before: Array[int] = []
var edit_meshes: Array[ArrayMesh] = [] # vertex_mesh_edit: the meshes whose positions are rewritten
var edit_blend: MeshInstance3D
var edit_skeleton: Skeleton3D
var opposite_spots: Array[Vector3] = [] # the other pose's crests: printed, to show the chosen crests tell the poses apart
var traced := true
# The skinned grid's bone pose until frame 22 of vertex_mesh_edit (its rest is identity).
const SKIN_POSE := Transform3D(Basis(Vector3.BACK, deg_to_rad(8.0)), Vector3(0.0, 0.25, 0.0))

func _ready():
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--shot="): shot = a.substr(7)
		if a.begins_with("--frames="): want = int(a.substr(9))
		if a.begins_with("--case="): which = a.substr(7)
		if a.begins_with("--hide="): hide = int(a.substr(7))
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	traced = not args.has("--raster")
	env.set("pathtracing_enabled", traced)
	env.set("pathtracing_denoiser", 0)
	env.set("pathtracing_samples_per_pixel", 4)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	cam = Camera3D.new()
	cam.position = Vector3(0, 2.5, 6)
	add_child(cam)
	cam.look_at(Vector3(0, 0.5, 0))
	var ground: MeshInstance3D = null
	if which != "skynocube" and which != "bgcolor":
		ground = _floor()
	if which.begins_with("vertex_"):
		# Bounce rays take no screen derivatives, so the check's material reads red to them: an unshaded floor shows
		# none of that light.
		var flat := StandardMaterial3D.new()
		flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		flat.albedo_color = Color(0.6, 0.6, 0.6)
		ground.material_override = flat
	match which:
		"lights_select":
			var rd := RenderingServer.get_rendering_device()
			# Look up the fork-only feature by name so stock Godot can still run --raster.
			if traced and (rd == null or not env.get("pathtracing_enabled") or
					not rd.has_feature(ClassDB.class_get_integer_constant("RenderingDevice", "SUPPORTS_RAYTRACING_PIPELINE"))):
				set_process(false)
				print("LIGHTS_SELECT CHECK FAIL missing ray tracing pipeline support")
				get_tree().quit(1)
				return
			want = maxi(want, 8) # Capture sun-only, two-spot sum_all, and four-spot select/cull/negative phases.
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
			ground.material_override = matte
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
			var left := _box(Vector3(-1.5, 1.2, 0), m)
			left.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_box(Vector3(1.5, 1.2, 0), m)
			# floor straight under each box, in front of it as the camera sees it
			probes = [Vector2(0.27, 0.72), Vector2(0.73, 0.72)]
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
		"vertex":
			var sh := Shader.new()
			sh.code = "shader_type spatial;\nrender_mode unshaded;\nvarying float rest_y;\nvoid vertex() { rest_y = VERTEX.y; VERTEX.y += 0.4 * sin(VERTEX.x * 3.0); }\nvoid fragment() { ALBEDO = rest_y > 0.1 ? vec3(0.9, 0.1, 0.1) : (rest_y < -0.1 ? vec3(0.1, 0.1, 0.9) : vec3(0.1, 0.8, 0.1)); }\n"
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
			checked = [p]
			bad_blue = true
		"vertex_mesh":
			cam.position = Vector3(0, 3.0, 5.5)
			cam.look_at(Vector3(0, 0.4, 0))
			var m := _invariant_material(false)
			var plain := MeshInstance3D.new()
			plain.mesh = _grid_mesh(false, 0)
			plain.position = Vector3(-2.0, 0.6, 0)
			plain.material_override = m
			add_child(plain)
			var packed := MeshInstance3D.new()
			packed.mesh = _grid_mesh(true, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
			packed.position = Vector3(0.0, 0.6, 0)
			packed.material_override = m
			add_child(packed)
			var blended := MeshInstance3D.new()
			blended.mesh = _blend_mesh()
			blended.set_blend_shape_value(0, 1.0)
			blended.position = Vector3(2.0, 0.6, 0)
			blended.material_override = m
			add_child(blended)
			var world := MeshInstance3D.new()
			world.mesh = _grid_mesh(true, 0)
			world.position = Vector3(3.6, 0.6, -0.6)
			world.rotation_degrees = Vector3(0, 25, 0)
			world.material_override = _invariant_material(false, true)
			add_child(world)
			checked = [plain, packed, blended, world]
			for g in [plain, packed]:
				spots.push_back(_crest(g.transform, func(px: float) -> Vector3: return _grid_rest(px), false))
			spots.push_back(_crest(blended.transform, func(px: float) -> Vector3: return _blend_rest(px), false))
			spots.push_back(_crest(world.transform, func(px: float) -> Vector3: return _grid_rest(px), true))
		"vertex_mm":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			checked = [
				_grid_multimesh(Vector3(-3.0, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, false, REC_CHECK | REC_CUSTOM | REC_COLOR), true, true),
				_grid_multimesh(Vector3(-1.0, 0, 0), _grid_mesh(false, 0), _invariant_material(false, false, false, REC_CHECK | REC_COLOR), false, true),
				_grid_multimesh(Vector3(1.0, 0, 0), _grid_mesh(true, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES), _invariant_material(false, false, false, REC_CHECK), false),
				_grid_multimesh(Vector3(3.0, 0, 0), _grid_mesh(true, 0), _invariant_material(true, false, false, REC_CHECK | REC_CUSTOM), true)]
		"vertex_mm_write":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			checked = [
				_grid_multimesh(Vector3(-1.5, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, true, REC_CHECK | REC_CUSTOM), true),
				_grid_multimesh(Vector3(1.5, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, true, REC_CHECK), false)]
			# Instance 0 is at one of two places, alternating by frame: traced, one of its two crests must be green and the
			# other one the frame before (a lost instance shows neither, a frozen one the same). Instances 1 and 2 keep theirs.
			spots.remove_at(3)
			spots.remove_at(0)
			var effect := RecordWriter.new()
			for g in checked:
				var t0: Transform3D = (g as MultiMeshInstance3D).multimesh.get_instance_transform(0)
				var up := Transform3D(t0.basis, t0.origin + RecordWriter.MOVE)
				if traced:
					alternating_spots.push_back([_crest(Transform3D(Basis(), g.position) * t0, func(px: float) -> Vector3: return _grid_rest(px), false),
							_crest(Transform3D(Basis(), g.position) * up, func(px: float) -> Vector3: return _grid_rest(px), false)])
				effect.multimeshes.push_back((g as MultiMeshInstance3D).multimesh.get_rid())
				effect.strides.push_back(16 if (g as MultiMeshInstance3D).multimesh.use_custom_data else 12)
				effect.records.push_back((g as MultiMeshInstance3D).multimesh.get_instance_transform(0))
				effect.origins.push_back(g.position)
			cam.compositor = Compositor.new()
			cam.compositor.compositor_effects = [effect]
		"vertex_mm_hold":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			release = args.has("--release")
			var held: bool = env.get("pathtracing_enabled") and not release
			# The third one's records gain color and custom data while held: the held trace must show neither, the
			# released and raster ones both.
			checked = [
				_grid_multimesh(Vector3(-2.0, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, false, REC_CHECK | REC_CUSTOM | REC_COLOR), true, true),
				_grid_multimesh(Vector3(0.0, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, false, REC_CHECK | REC_COLOR), false, true),
				_grid_multimesh(Vector3(2.0, 0, 0), _grid_mesh(true, 0), _invariant_material(false, false, false, REC_CHECK if held else REC_CHECK | REC_CUSTOM | REC_COLOR), false)]
			if release:
				want = 70
			moved_spots = spots.duplicate()
			for k in checked.size():
				var mm: MultiMesh = (checked[k] as MultiMeshInstance3D).multimesh
				moved_spots[k * 3 + 1] = _crest(Transform3D(Basis(), checked[k].position) * _hold_moved(mm.get_instance_transform(1)),
						func(px: float) -> Vector3: return _grid_rest(px), false)
			if not held:
				opposite_spots = spots
				spots = moved_spots
			else:
				opposite_spots = moved_spots
		"vertex_mesh_edit":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			release = args.has("--release")
			if release:
				want = 70
			var held: bool = env.get("pathtracing_enabled") and not release
			var m := _invariant_material(false)
			var plain := _mesh_at(_grid_mesh(true, 0), Vector3(-3.5, 0.6, 0), m)
			var packed := _mesh_at(_grid_mesh(true, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES), Vector3(-1.75, 0.6, 0), m)
			edit_blend = _mesh_at(_blend_mesh(), Vector3(0.0, 0.6, 0), m)
			edit_blend.set_blend_shape_value(0, 1.0)
			edit_skeleton = _skinned_grid(Vector3(1.75, 0.6, 0), m)
			var skinned: MeshInstance3D = edit_skeleton.get_child(0)
			var mm_mesh := _grid_mesh(true, 0)
			spots.clear()
			var mmi := _grid_multimesh(Vector3(3.5, 0, 0), mm_mesh, m, false)
			spots.clear()
			edit_meshes = [plain.mesh, packed.mesh, mm_mesh]
			# Held, the edited grids fall back to their static meshes (a rebuild the scheduler holds), so only the
			# deformed outputs are checked: the held triangles must re-run vertex() from the positions they were drawn
			# from. Released and raster: every object, with the crests of the new positions.
			var t_blend := edit_blend.transform
			var t_skin := Transform3D(Basis(), edit_skeleton.position)
			var held_spots: Array[Vector3] = [
				_crest(t_blend, func(px: float) -> Vector3: return _blend_rest(px), false),
				_crest(t_skin, func(px: float) -> Vector3: return SKIN_POSE * _grid_rest(px), false)]
			var new_spots: Array[Vector3] = [
				_crest(t_blend, func(px: float) -> Vector3: return _grid_rest(px), false),
				_crest(t_skin, func(px: float) -> Vector3: return _grid_rest(px), false)]
			if held:
				checked = [edit_blend, skinned]
				spots = held_spots
				opposite_spots = new_spots
			else:
				checked = [plain, packed, edit_blend, skinned, mmi]
				spots = new_spots
				opposite_spots = held_spots
				for g in [plain, packed]:
					spots.push_back(_crest(g.transform, func(px: float) -> Vector3: return _grid_mirrored(px), false))
				for k in 3:
					spots.push_back(_crest(Transform3D(Basis(), mmi.position) * mmi.multimesh.get_instance_transform(k),
							func(px: float) -> Vector3: return _grid_mirrored(px), false))
		"vertex_mesh_preopaque":
			# Every frame a PRE_OPAQUE CompositorEffect mirrors the heights of three grids (a mesh, a compressed mesh, the
			# mesh of a MultiMesh) with mesh_surface_update_vertex_region, or puts them back: after this frame's capture
			# read them and before its trace. The trace must re-run vertex() from the positions the capture read.
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			var m := _invariant_material(false)
			var plain := _mesh_at(_grid_mesh(true, 0), Vector3(-2.5, 0.6, 0), m)
			var packed := _mesh_at(_grid_mesh(true, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES), Vector3(-0.5, 0.6, 0), m)
			var mm_mesh := _grid_mesh(true, 0)
			var mmi := _grid_multimesh(Vector3(2.0, 0, 0), mm_mesh, m, false)
			# Its UVs mirrored instead (surface_update_attribute_region): vertex() bends it by UV.x.
			var by_uv := _mesh_at(_grid_mesh(true, 0), Vector3(0.6, 0.6, 2.0), _invariant_material(false, false, false, 0, true))
			# Its bend is sin(4 pi UV.x), which mirroring UV.x negates: a crest at UV.x 1/8 (px -0.6), or with the UVs
			# mirrored at UV.x 3/8 (px -0.2). One of the two is green each frame, and the other the frame before.
			var uv_crest := func(px: float) -> Vector3: return by_uv.transform * (_grid_rest(px) + Vector3(0.0, 0.25, 0.0))
			alternating_spots.push_back([uv_crest.call(-0.6), uv_crest.call(-0.2)])
			var mm_uv_mesh := _grid_mesh(true, 0)
			var mm_uv := _grid_multimesh(Vector3(3.6, 0, 1.2), mm_uv_mesh, _invariant_material(false, false, false, 0, true), false)
			checked = [plain, packed, mmi, by_uv, mm_uv]
			spots.clear()
			var effect := VertexEditor.new()
			for mesh in [plain.mesh, packed.mesh, mm_mesh]:
				effect.meshes.push_back(mesh.get_rid())
				effect.prefixes.push_back(_position_prefix(mesh, false))
				effect.mirrored.push_back(_position_prefix(mesh, true))
			for mesh: ArrayMesh in [by_uv.mesh, mm_uv_mesh]:
				var attrs: PackedByteArray = RenderingServer.mesh_get_surface(mesh.get_rid(), 0)["attribute_data"]
				var flipped := attrs.duplicate()
				assert(attrs.size() == 8 * mesh.surface_get_array_len(0)) # UV only, float2
				for i in attrs.size() / 8:
					flipped.encode_float(i * 8, 1.0 - attrs.decode_float(i * 8))
				effect.attr_meshes.push_back(mesh.get_rid())
				effect.attrs.push_back(attrs)
				effect.attrs_flipped.push_back(flipped)
			for g in [plain, packed]:
				either_spots.push_back([_crest(g.transform, func(px: float) -> Vector3: return _grid_rest(px), false),
						_crest(g.transform, func(px: float) -> Vector3: return _grid_mirrored(px), false)])
			for k in 3:
				var t := Transform3D(Basis(), mmi.position) * mmi.multimesh.get_instance_transform(k)
				either_spots.push_back([_crest(t, func(px: float) -> Vector3: return _grid_rest(px), false),
						_crest(t, func(px: float) -> Vector3: return _grid_mirrored(px), false)])
			cam.compositor = Compositor.new()
			cam.compositor.compositor_effects = [effect]
		"vertex_particles":
			# Particles frozen where they were emitted, drawn with two passes of different meshes: each pass's capture
			# must re-run vertex() from its own mesh's positions and its own records.
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			var p := GPUParticles3D.new()
			p.amount = 6
			p.lifetime = 1000.0
			p.explosiveness = 1.0
			p.preprocess = 0.1
			p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 3, 6))
			var pm := ParticleProcessMaterial.new()
			pm.gravity = Vector3.ZERO
			pm.initial_velocity_min = 0.0
			pm.initial_velocity_max = 0.0
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(2.0, 0.3, 1.0)
			p.process_material = pm
			# Pass 1 shows green where the check holds, pass 2 blue; each must show. Pass 2's mesh is rewritten every frame
			# in PRE_OPAQUE (heights mirrored, or put back), after the capture read it and before the trace.
			p.draw_passes = 2
			var pass1 := _grid_mesh(true, 0)
			pass1.surface_set_material(0, _invariant_material(false))
			var pass2 := _lifted(_grid_mesh(false, 0), Vector3(0.0, 0.8, -0.3))
			pass2.surface_set_material(0, _invariant_material(false, false, false, 0, false, true))
			p.draw_pass_1 = pass1
			p.draw_pass_2 = pass2
			p.position = Vector3(0, 0.3, -0.5)
			add_child(p)
			checked = [p, p]
			checked_channel = [1, 2]
			# Raster draws its depth prepass before the edit and its opaque pass after: traced only.
			if traced:
				var effect := VertexEditor.new()
				effect.meshes.push_back(pass2.get_rid())
				effect.prefixes.push_back(_position_prefix(pass2, false))
				effect.mirrored.push_back(_position_prefix(pass2, true))
				cam.compositor = Compositor.new()
				cam.compositor.compositor_effects = [effect]

# vertex() bends the surface; posed_world is the bent point in world space. Where the tracer re-runs vertex() from the
# wrong point (the bent one, another vertex, the wrong instance matrix), posed_world misses the point being shaded.
# A zero derivative of it means the neighbour passes re-ran vertex() at the centre point.
# world_coords: render_mode world_vertex_coords, VERTEX is in world space going in, and the bend follows world x and z.
# records: what a MultiMesh instance's records must hold, REC_* flags. REC_CUSTOM: custom data that is the instance's
# origin in world space (_record_custom), else INSTANCE_CUSTOM must read 0. REC_COLOR: the color _record_color of that
# origin, else COLOR must read white.
# A record read at the wrong offset, or from other records than the transform's, shows red.
const REC_CHECK := 1
const REC_CUSTOM := 2
const REC_COLOR := 4
# uv_bend: the bend follows UV.x instead of the position, so vertex() reads the surface's attributes.
# ok_blue: blue where the check holds instead of green (a second object in the same columns).
func _invariant_material(discard_bad: bool, world_coords := false, uses_time := false, records := 0, uv_bend := false, ok_blue := false) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, cull_disabled%s;
varying vec3 posed_world;
varying float records_ok;
void vertex() {
	records_ok = 1.0;
	%s
	VERTEX.y += 0.25 * sin(%s)%s;
	posed_world = %s;
}
void fragment() {
	vec3 shaded_world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float slope = fwidth(posed_world.x) + fwidth(posed_world.z);
	bool ok = distance(shaded_world, posed_world) < 0.03 && slope > 1e-5 && records_ok > 0.5;
	%s
	ALBEDO = ok ? %s : vec3(0.9, 0.1, 0.1);
}
""" % [", world_vertex_coords" if world_coords else "",
			"""vec3 origin = MODEL_MATRIX[3].xyz;
	bool custom_ok = distance(INSTANCE_CUSTOM, vec4(origin, 1.0)) < 1e-3;
	bool custom_none = INSTANCE_CUSTOM == vec4(0.0);
	bool color_ok = distance(COLOR, vec4(origin * 0.1 + vec3(0.5), 0.25)) < 1e-3;
	bool color_none = COLOR == vec4(1.0);
	records_ok = %s && %s ? 1.0 : 0.0;""" % ["custom_ok" if records & REC_CUSTOM else "custom_none", "color_ok" if records & REC_COLOR else "color_none"]
			if records else "",
			"UV.x * 12.566371" if uv_bend else "VERTEX.x * 6.0 + VERTEX.z * 2.0",
			" + 0.0 * TIME" if uses_time else "",
			"VERTEX" if world_coords else "(MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz",
			"if (!ok) { discard; }" if discard_bad else "",
			"vec3(0.1, 0.1, 0.8)" if ok_blue else "vec3(0.1, 0.8, 0.1)"]
	var m := ShaderMaterial.new()
	m.shader = sh
	return m

# A 1.6 x 1.0 grid whose rest height slopes in x and z, so no two vertices share a position and a read of the wrong
# vertex shows. Indexed ones list their triangles shuffled (fixed seed); compressed ones sit in an offset, non-unit box.
func _grid_mesh(indexed: bool, flags: int) -> ArrayMesh:
	var nx := 32
	var nz := 8
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	for z in nz + 1:
		for x in nx + 1:
			var px := -0.8 + 1.6 * x / nx
			var pz := -0.5 + 1.0 * z / nz
			verts.push_back(Vector3(px, 0.3 + 0.15 * px + 0.1 * pz, pz))
			uvs.push_back(Vector2(float(x) / nx, float(z) / nz))
	var tris: Array = []
	for z in nz:
		for x in nx:
			var a := z * (nx + 1) + x
			tris.push_back([a, a + nx + 1, a + 1])
			tris.push_back([a + 1, a + nx + 1, a + nx + 2])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in range(tris.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = tris[i]
		tris[i] = tris[j]
		tris[j] = t
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	if indexed:
		var idx := PackedInt32Array()
		for t in tris:
			idx.append_array(PackedInt32Array(t))
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = idx
	else:
		var v2 := PackedVector3Array()
		var uv2 := PackedVector2Array()
		for t in tris:
			for k in 3:
				v2.push_back(verts[t[k]])
				uv2.push_back(uvs[t[k]])
		arrays[Mesh.ARRAY_VERTEX] = v2
		arrays[Mesh.ARRAY_TEX_UV] = uv2
	var normals := PackedVector3Array()
	normals.resize((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	if flags & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES:
		assert(mesh.surface_get_format(0) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	return mesh

# The grid with one blend shape that lifts and tilts it: at weight 1 vertex() reads the blended positions.
func _blend_mesh() -> ArrayMesh:
	var base := _grid_mesh(true, 0)
	var arrays := base.surface_get_arrays(0)
	var shape := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	for i in shape.size():
		shape[i] += _BLEND_LIFT(shape[i].x)
	var shape_arrays := []
	shape_arrays.resize(Mesh.ARRAY_MAX)
	shape_arrays[Mesh.ARRAY_VERTEX] = shape
	shape_arrays[Mesh.ARRAY_NORMAL] = arrays[Mesh.ARRAY_NORMAL]
	var mesh := ArrayMesh.new()
	mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED # the shape holds positions, not offsets
	mesh.add_blend_shape("lift")
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [shape_arrays])
	return mesh

# What the blend shape adds at px: enough that a crest of one pose is off the other pose's sheet.
static func _BLEND_LIFT(px: float) -> Vector3:
	return Vector3(0.0, 0.6 + 0.2 * px, 0.1 * px)

static func _blend_rest(px: float) -> Vector3:
	return _grid_rest(px) + _BLEND_LIFT(px)

# The grid's rest point on its middle line (pz = 0) at px.
static func _grid_rest(px: float) -> Vector3:
	return Vector3(px, 0.3 + 0.15 * px, 0.0)

# The same after _mirror_heights: y -> 0.6 - y (the grid's heights run 0.13 to 0.47).
static func _grid_mirrored(px: float) -> Vector3:
	return Vector3(px, 0.3 - 0.15 * px, 0.0)

# The position bytes of the mesh's surface 0 (its vertex buffer's first vertex_count positions: float3, or UNORM16 x4 in
# the surface box when compressed); mirrored: every height mirrored inside the surface box, so a compressed position
# stays in range and the box is unchanged.
static func _position_prefix(mesh: ArrayMesh, mirrored: bool) -> PackedByteArray:
	var surf: Dictionary = RenderingServer.mesh_get_surface(mesh.get_rid(), 0)
	var compressed: bool = int(surf["format"]) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var count: int = int(surf["vertex_count"])
	var data: PackedByteArray = surf["vertex_data"]
	var stride := 8 if compressed else 12
	var prefix := data.slice(0, count * stride)
	if not mirrored:
		return prefix
	if compressed:
		for i in count:
			prefix.encode_u16(i * 8 + 2, 65535 - prefix.decode_u16(i * 8 + 2))
	else:
		var box: AABB = surf["aabb"]
		var sum := 2.0 * box.position.y + box.size.y
		for i in count:
			prefix.encode_float(i * 12 + 4, sum - prefix.decode_float(i * 12 + 4))
	return prefix

# Rewrites the mesh's positions in place (surface_update_vertex_region), heights mirrored.
static func _mirror_heights(mesh: ArrayMesh) -> void:
	mesh.surface_update_vertex_region(0, 0, _position_prefix(mesh, true))

# A copy of the mesh with every position moved by d.
static func _lifted(mesh: ArrayMesh, d: Vector3) -> ArrayMesh:
	var arrays := mesh.surface_get_arrays(0)
	var v := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	for i in v.size():
		v[i] += d
	arrays[Mesh.ARRAY_VERTEX] = v
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out

func _mesh_at(mesh: Mesh, at: Vector3, m: Material) -> MeshInstance3D:
	var g := MeshInstance3D.new()
	g.mesh = mesh
	g.position = at
	g.material_override = m
	add_child(g)
	return g

# The grid skinned to one bone (rest identity) posed at SKIN_POSE, under a Skeleton3D at `at`: vertex() reads the
# skinned positions.
func _skinned_grid(at: Vector3, m: Material) -> Skeleton3D:
	var skel := Skeleton3D.new()
	skel.position = at
	skel.add_bone("b")
	skel.set_bone_rest(0, Transform3D())
	skel.set_bone_pose(0, SKIN_POSE)
	add_child(skel)
	var arrays := _grid_mesh(true, 0).surface_get_arrays(0)
	var n := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	for i in n:
		bones.append_array([0, 0, 0, 0])
		weights.append_array([1.0, 0.0, 0.0, 0.0])
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var g := MeshInstance3D.new()
	g.mesh = mesh
	g.material_override = m
	skel.add_child(g)
	g.skeleton = NodePath("..")
	return skel

# A crest of the bend on the middle line, flat there so it shows broad from above: the bent point in world space.
# rest(px) is the position vertex() reads; world_coords: it reads and bends in world space.
static func _crest(xform: Transform3D, rest: Callable, world_coords: bool) -> Vector3:
	var best := 0.0
	var best_s := -2.0
	for i in 161:
		var px := -0.4 + 0.8 * i / 160.0
		var v: Vector3 = rest.call(px)
		if world_coords:
			v = xform * v
		var sv := sin(v.x * 6.0 + v.z * 2.0)
		if sv > best_s:
			best_s = sv
			best = px
	var r: Vector3 = rest.call(best)
	return (xform * r + Vector3(0.0, 0.25 * best_s, 0.0)) if world_coords else xform * (r + Vector3(0.0, 0.25 * best_s, 0.0))

# Three instances one behind and above the other, each turned and scaled its own way.
# custom / colors: each instance's custom data is its origin in world space, its color _record_color of it.
func _grid_multimesh(at: Vector3, mesh: Mesh, m: Material, custom: bool, colors := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = custom
	mm.use_colors = colors
	mm.mesh = mesh
	mm.instance_count = 3
	for i in 3:
		var basis := Basis(Vector3.UP, deg_to_rad(12.0 * i - 12.0)).scaled(Vector3.ONE * (0.8 + 0.15 * i))
		var xform := Transform3D(basis, Vector3(0.1 * i, 0.5 * i, -1.6 * i))
		mm.set_instance_transform(i, xform)
		spots.push_back(_crest(Transform3D(Basis(), at) * xform, func(px: float) -> Vector3: return _grid_rest(px), false))
		if custom:
			mm.set_instance_custom_data(i, _record_custom(at + xform.origin))
		if colors:
			mm.set_instance_color(i, _record_color(at + xform.origin))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.position = at
	mmi.material_override = m
	add_child(mmi)
	return mmi

# Screen x range (pixels) of a checked object's bounds, widened by the wave vertex() adds.
func _columns_of(g: GeometryInstance3D, width: int) -> Vector2i:
	var box := g.global_transform * ((g as GPUParticles3D).visibility_aabb if g is GPUParticles3D else g.get_aabb()).grow(0.3)
	var lo := INF
	var hi := -INF
	for i in 8:
		var x := cam.unproject_position(box.get_endpoint(i)).x
		lo = min(lo, x)
		hi = max(hi, x)
	return Vector2i(clampi(int(lo), 0, width), clampi(int(hi), 0, width))

# Which of the pair's two world points is green (the other not): 0 or 1, else -1.
func _which_green(img: Image, pair: Array) -> int:
	var a := _green_around(img, cam.unproject_position(pair[0])) >= 8
	var b := _green_around(img, cam.unproject_position(pair[1])) >= 8
	return 0 if a and not b else (1 if b and not a else -1)

# Green pixels in the 5 x 5 square around c.
static func _green_around(img: Image, c: Vector2) -> int:
	var green := 0
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var x := clampi(int(c.x) + dx, 0, img.get_width() - 1)
			var y := clampi(int(c.y) + dy, 0, img.get_height() - 1)
			if _is_class(img.get_pixel(x, y), 1):
				green += 1
	return green

static func _is_class(c: Color, ch: int) -> bool:
	var v := [c.r, c.g, c.b]
	var main: float = v[ch]
	return main > 0.5 and main > 2.0 * v[(ch + 1) % 3] and main > 2.0 * v[(ch + 2) % 3]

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

static func _record_custom(origin: Vector3) -> Color:
	return Color(origin.x, origin.y, origin.z, 1.0)

static func _record_color(origin: Vector3) -> Color:
	var c := origin * 0.1 + Vector3(0.5, 0.5, 0.5)
	return Color(c.x, c.y, c.z, 0.25)

static func _hold_moved(t: Transform3D) -> Transform3D:
	return Transform3D(t.basis, t.origin + Vector3(0.0, -0.5, 4.0)) # onto open floor in front of instance 0

func _check_lights_select(img: Image) -> bool:
	# Both patches are in range. The first is outside all cones; overlap is inside both Phase 1 spots.
	var outside := Vector2i(cam.unproject_position(Vector3(0, 0, -2.5)))
	var overlap := Vector2i(cam.unproject_position(Vector3.ZERO))
	var cull_green := Vector2i(cam.unproject_position(Vector3(-2.0, 0.0, 2.0)))
	var neg_patch := Vector2i(cam.unproject_position(Vector3(2.0, 0.0, 2.0)))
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
	var neg_max_delta := 1.0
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
			neg_max_delta = maxf(neg_max_delta, neg_delta) if n > 1 else neg_delta
	var rmse_p1 := sqrt(error_sq_p1 / n)
	var rmse_p2 := sqrt(error_sq_p2 / n)
	var ok := (min_sun > 0.1 and dropouts_p1 == 0 and dropouts_p2 == 0 and rmse_p1 < 0.01 and rmse_p2 < 0.01
			and min_red > 0.05 and min_blue > 0.05 and cull_min_green > 0.05 and neg_max_delta < -0.1)
	print("PT-CHECK lights_select sun_min=%.4f (>0.1) dropouts=%d+%d/%d (=0) rmse=%.5f/%.5f (<0.01)" % [
			min_sun, dropouts_p1, dropouts_p2, n, rmse_p1, rmse_p2],
			" overlap_min_gain R=%.4f B=%.4f (>0.05) cull_min_G=%.4f (>0.05) neg_max_delta=%.4f (<-0.1)" % [
			min_red, min_blue, cull_min_green, neg_max_delta])
	print("LIGHTS_SELECT CHECK ", "PASS" if ok else "FAIL")
	return ok

func _process(_d):
	frames += 1
	if which == "lights_select" and frames == want - 4:
		sun_only = get_viewport().get_texture().get_image()
		for x in [-0.555, 0.555]:
			var spot := SpotLight3D.new()
			spot.position = Vector3(x, 2, 0)
			spot.rotation_degrees = Vector3(-90, 0, 0)
			spot.light_color = Color.RED if x < 0.0 else Color.BLUE
			spot.light_energy = 4.0
			spot.spot_range = 10.0
			spot.spot_angle = 35.0
			spot.shadow_enabled = false
			add_child(spot)
	if which == "lights_select" and frames == want - 2:
		two_spots = get_viewport().get_texture().get_image()
		var green_spot := SpotLight3D.new()
		green_spot.position = Vector3(-2.0, 2.0, 2.0)
		green_spot.rotation_degrees = Vector3(-90, 0, 0)
		green_spot.light_color = Color.GREEN
		green_spot.light_energy = 4.0
		green_spot.spot_range = 10.0
		green_spot.spot_angle = 25.0
		green_spot.light_size = 0.25
		green_spot.shadow_enabled = false
		add_child(green_spot)
		var neg_spot := SpotLight3D.new()
		neg_spot.position = Vector3(2.0, 2.0, 2.0)
		neg_spot.rotation_degrees = Vector3(-90, 0, 0)
		neg_spot.light_color = Color.WHITE
		neg_spot.light_energy = 3.0
		neg_spot.spot_range = 10.0
		neg_spot.spot_angle = 25.0
		neg_spot.light_negative = true
		neg_spot.shadow_enabled = false
		add_child(neg_spot)
	if which == "vertex_mm_hold":
		if frames == 20:
			ProjectSettings.set_setting("rendering/pathtracing/dynamic_blas_max_operations", 0)
		if frames == 22:
			for k in checked.size():
				var mm: MultiMesh = (checked[k] as MultiMeshInstance3D).multimesh
				var xforms: Array[Transform3D] = []
				for i in 3:
					xforms.push_back(mm.get_instance_transform(i))
				xforms[1] = _hold_moved(xforms[1])
				var at := checked[k].position
				if k == 2:
					# Records 12 -> 20 floats (color and custom data) with the same instance count, behind the resource's back.
					RenderingServer.multimesh_allocate_data(mm.get_rid(), 3, RenderingServer.MULTIMESH_TRANSFORM_3D, true, true)
					var buf := PackedFloat32Array()
					for i in 3:
						var t := xforms[i]
						var c := _record_color(at + t.origin)
						var u := _record_custom(at + t.origin)
						buf.append_array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x, t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y,
								t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z, c.r, c.g, c.b, c.a, u.r, u.g, u.b, u.a])
					RenderingServer.multimesh_set_buffer(mm.get_rid(), buf)
				else:
					mm.set_instance_transform(1, xforms[1])
					if mm.use_custom_data:
						mm.set_instance_custom_data(1, _record_custom(at + xforms[1].origin))
					if mm.use_colors:
						mm.set_instance_color(1, _record_color(at + xforms[1].origin))
		if release and frames == 41:
			ProjectSettings.set_setting("rendering/pathtracing/dynamic_blas_max_operations", 2000)
	if which == "vertex_mesh_edit":
		if frames == 20:
			ProjectSettings.set_setting("rendering/pathtracing/dynamic_blas_max_operations", 0)
		if frames == 22:
			for mesh in edit_meshes:
				_mirror_heights(mesh)
			edit_blend.set_blend_shape_value(0, 0.0)
			edit_skeleton.set_bone_pose(0, Transform3D())
		if release and frames == 41:
			ProjectSettings.set_setting("rendering/pathtracing/dynamic_blas_max_operations", 2000)
	if frames == 1 and hide >= 0 and hide < checked.size():
		checked[hide].visible = false
	if frames == want - 1 and not alternating_spots.is_empty():
		var before := get_viewport().get_texture().get_image()
		for pair in alternating_spots:
			alternating_before.push_back(_which_green(before, pair))
	if frames == want:
		var img := get_viewport().get_texture().get_image()
		if shot != "":
			img.save_png(shot)
		if which == "lights_select":
			get_tree().quit(0 if _check_lights_select(img) else 1)
			return
		var out := "PT-CHECK " + which
		for pr in probes:
			var c := img.get_pixel(int(pr.x * img.get_width()), int(pr.y * img.get_height()))
			out += " (%.3f %.3f %.3f)" % [c.r, c.g, c.b]
		var failed := false
		# Objects can share columns; each column range is judged on its own, so neighbours must not be red either.
		for gi in checked.size():
			var g := checked[gi]
			var ch: int = checked_channel[gi] if gi < checked_channel.size() else 1
			var col := _columns_of(g, img.get_width())
			var green := 0
			var bad := 0
			for y in img.get_height():
				for x in range(col.x, col.y):
					var c := img.get_pixel(x, y)
					if _is_class(c, ch):
						green += 1
					elif _is_class(c, 0) or (bad_blue and _is_class(c, 2)):
						bad += 1
			var ok := green >= min_green and bad * 100 < green + bad
			failed = failed or not ok
			out += " [x %d-%d green %d bad %d %s]" % [col.x, col.y, green, bad, "ok" if ok else "FAIL"]
		for p in spots:
			var c := cam.unproject_position(p)
			var green := _green_around(img, c)
			var ok := green >= 8 # a strip a few pixels wide seen from above; a lost instance shows none
			failed = failed or not ok
			if not ok:
				out += " [crest at (%d, %d) green %d/25 FAIL]" % [int(c.x), int(c.y), green]
		# Raster draws the depth prepass before a PRE_OPAQUE write and the opaque pass after it: not checked there.
		for pair in (either_spots if traced else []):
			var best := 0
			for p in pair:
				best = max(best, _green_around(img, cam.unproject_position(p)))
			var ok := best >= 8
			failed = failed or not ok
			if not ok:
				out += " [neither crest of a moving instance green FAIL]"
		if alternating_before.size() != alternating_spots.size():
			failed = true # --frames=1: no frame before to compare with
			out += " [alternating poses need two frames FAIL]"
		for k in mini(alternating_spots.size(), alternating_before.size()):
			var now := _which_green(img, alternating_spots[k])
			var ok: bool = now >= 0 and alternating_before[k] >= 0 and now != alternating_before[k]
			failed = failed or not ok
			out += " [alternating pose %d then %d %s]" % [alternating_before[k], now, "ok" if ok else "FAIL"]
		if not opposite_spots.is_empty():
			out += " [other pose's crests green:"
			for p in opposite_spots:
				out += " %d" % _green_around(img, cam.unproject_position(p))
			out += "]"
		if not spots.is_empty() or not either_spots.is_empty():
			out += " [%d crests, %d either-or crests checked]" % [spots.size(), either_spots.size()]
		print(out)
		get_tree().quit(1 if failed else 0)

# Rewrites instance 0's record of each MultiMesh before the opaque pass, on the render thread, through the buffer RID:
# a write the MultiMesh's own storage never sees. Odd frames move the origin by MOVE, even frames put it back. Both
# halves are written when the buffer holds motion vectors (the current one is not known here).
class RecordWriter extends CompositorEffect:
	var multimeshes: Array[RID] = []
	var strides: Array[int] = []
	var records: Array[Transform3D] = []
	var origins: Array[Vector3] = [] # MultiMesh positions: custom data (stride 16) is the instance's world origin
	var sizes: Array[int] = []
	var count := 0
	const MOVE := Vector3(0.0, 0.0, 3.0) # onto open floor in front of the MultiMesh, so the two places don't overlap

	func _init():
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE

	func _render_callback(_type: int, _data: RenderData):
		var rd := RenderingServer.get_rendering_device()
		count += 1
		for i in multimeshes.size():
			var buffer := RenderingServer.multimesh_get_buffer_rd_rid(multimeshes[i])
			if sizes.size() <= i:
				sizes.push_back(rd.buffer_get_data(buffer).size())
			var t := records[i]
			if count % 2 == 1:
				t.origin += MOVE
			var floats := PackedFloat32Array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x,
					t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y,
					t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z])
			if strides[i] == 16:
				var o := origins[i] + t.origin
				floats.append_array([o.x, o.y, o.z, 1.0])
			var row := floats.to_byte_array()
			var half := 3 * strides[i] * 4
			var at := 0
			while at + row.size() <= sizes[i]:
				rd.buffer_update(buffer, at, row.size(), row)
				at += half

# Every frame, before the opaque pass (after the capture draws, before the trace), sets the positions of each mesh to
# its mirrored or its own prefix, alternating, through the RenderingServer on the render thread.
class VertexEditor extends CompositorEffect:
	var meshes: Array[RID] = []
	var prefixes: Array[PackedByteArray] = []
	var mirrored: Array[PackedByteArray] = []
	var attr_meshes: Array[RID] = [] # their attributes (UV only) are mirrored in u instead
	var attrs: Array[PackedByteArray] = []
	var attrs_flipped: Array[PackedByteArray] = []
	var count := 0

	func _init():
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE

	func _render_callback(_type: int, _data: RenderData):
		count += 1
		for i in meshes.size():
			RenderingServer.mesh_surface_update_vertex_region(meshes[i], 0, 0, mirrored[i] if count % 2 == 1 else prefixes[i])
		for i in attr_meshes.size():
			RenderingServer.mesh_surface_update_attribute_region(attr_meshes[i], 0, 0, attrs_flipped[i] if count % 2 == 1 else attrs[i])

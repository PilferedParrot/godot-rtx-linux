extends Node3D
# Small correctness cases for the path tracer, each against the rasterizer with --raster.
#   --case=emissive    three texture-less emissive boxes, energy 1, 4 and 16, in a dim world: three brightnesses.
#   --case=skynocube   sky background with ambient and reflection sources disabled: the sky keeps its gradient.
#   --case=bgcolor     Environment.BG_COLOR (blue) background: blue, not black.
#   --case=castshadow  two boxes over the floor, the left with cast_shadow off: only the right one shadows the floor.
#   --case=triplanar   a box and a sphere with a checker in StandardMaterial3D triplanar mapping, scaled 2x.
#   --case=vertex      a plane whose vertex() bends it into a wave (captured geometry) and keeps the height it read
#                      in a varying: all green, as raster; red crests and blue troughs mean vertex() ran on the bent copy.
#   --case=vertex_mesh four captured meshes (non-indexed, compressed with an offset box, a blend shape at weight 1,
#                      render_mode world_vertex_coords) and
#   --case=vertex_mm   four captured MultiMeshes of three instances each (indexed with custom data, non-indexed with
#                      transforms only, compressed with transforms only, and one that discards where the check fails,
#                      for any-hit): vertex() bends each, and a varying of the bent point in world space must land on
#                      the point being shaded, with a non-zero screen derivative. Green where it does, red where not.
#   --case=vertex_mm_write two such MultiMeshes (custom data; transforms only) whose instance 0 record a PRE_OPAQUE
#                      CompositorEffect rewrites through multimesh_get_buffer_rd_rid every frame, alternating its
#                      origin by 0.2 m: after the capture read the records and before the trace. vertex() reads TIME,
#                      so every frame is captured again. The hit shaders must read the records the capture read.
#   --case=vertex_mm_hold three such MultiMeshes (custom data; transforms only; transforms only, reallocated with custom
#                      data while held). From frame 20 the scheduler may update nothing (dynamic_blas_max_operations 0),
#                      so captures are held; at frame 22 instance 1 moves 0.4 m and takes new custom data, and the third
#                      MultiMesh's records change shape. Checked at frame 40: the held triangles with their own records
#                      (crests where they were). --release lifts the budget at frame 41 and checks at frame 70 instead:
#                      crests where instance 1 went. --raster has no hold and checks the moved crests at once.
# Frame --frames=<n> (default 60) prints the probe pixels; --shot=<png> also saves it; --hide=<n> hides checked object n
# (to see its checks fail). The vertex cases assert: each
# object's screen column must show enough green and under 1% red (the vertex case: red and blue), and a crest of
# each mesh and MultiMesh instance must be green (a whole object or instance lost), else exit code 1.
var frames := 0
var want := 60
var shot := ""
var which := "emissive"
var probes: Array[Vector2] = []
# Asserted cases: the objects checked, each in the screen columns its bounds cover, and the colour classes that fail it.
var checked: Array[GeometryInstance3D] = []
var spots: Array[Vector3] = [] # world points that must be green: a crest of each mesh and MultiMesh instance
var cam: Camera3D
var hide := -1
var min_green := 300
var bad_blue := false
var release := false # vertex_mm_hold: lift the hold again
var moved_spots: Array[Vector3] = []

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
	env.set("pathtracing_enabled", not args.has("--raster"))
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
			spots.push_back(_crest(blended.transform, func(px: float) -> Vector3: return _grid_rest(px) + Vector3(0.0, 0.2 + 0.2 * px, 0.1 * px), false))
			spots.push_back(_crest(world.transform, func(px: float) -> Vector3: return _grid_rest(px), true))
		"vertex_mm":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			var m := _invariant_material(false)
			checked = [
				_grid_multimesh(Vector3(-3.0, 0, 0), _grid_mesh(true, 0), m, true),
				_grid_multimesh(Vector3(-1.0, 0, 0), _grid_mesh(false, 0), m, false),
				_grid_multimesh(Vector3(1.0, 0, 0), _grid_mesh(true, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES), m, false),
				_grid_multimesh(Vector3(3.0, 0, 0), _grid_mesh(true, 0), _invariant_material(true), false)]
		"vertex_mm_write":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			var m := _invariant_material(false, false, true)
			var spots_before := spots.size()
			checked = [
				_grid_multimesh(Vector3(-1.5, 0, 0), _grid_mesh(true, 0), m, true),
				_grid_multimesh(Vector3(1.5, 0, 0), _grid_mesh(true, 0), m, false)]
			# Instance 0 moves every frame: no crest of it can be placed. The column checks still see a mismatch as red.
			spots.resize(spots_before)
			var effect := RecordWriter.new()
			for g in checked:
				effect.multimeshes.push_back((g as MultiMeshInstance3D).multimesh.get_rid())
				effect.strides.push_back(16 if (g as MultiMeshInstance3D).multimesh.use_custom_data else 12)
				effect.records.push_back((g as MultiMeshInstance3D).multimesh.get_instance_transform(0))
			cam.compositor = Compositor.new()
			cam.compositor.compositor_effects = [effect]
		"vertex_mm_hold":
			cam.position = Vector3(0, 4.0, 6.5)
			cam.look_at(Vector3(0, 0.6, -1.5))
			var m := _invariant_material(false)
			checked = [
				_grid_multimesh(Vector3(-2.0, 0, 0), _grid_mesh(true, 0), m, true),
				_grid_multimesh(Vector3(0.0, 0, 0), _grid_mesh(true, 0), m, false),
				_grid_multimesh(Vector3(2.0, 0, 0), _grid_mesh(true, 0), m, false)]
			release = args.has("--release")
			if release:
				want = 70
			moved_spots = spots.duplicate()
			for k in checked.size():
				var mm: MultiMesh = (checked[k] as MultiMeshInstance3D).multimesh
				moved_spots[k * 3 + 1] = _crest(Transform3D(Basis(), checked[k].position) * _hold_moved(mm.get_instance_transform(1)),
						func(px: float) -> Vector3: return _grid_rest(px), false)
			if not env.get("pathtracing_enabled") or release:
				spots = moved_spots

# vertex() bends the surface; posed_world is the bent point in world space. Where the tracer re-runs vertex() from the
# wrong point (the bent one, another vertex, the wrong instance matrix), posed_world misses the point being shaded.
# A zero derivative of it means the neighbour passes re-ran vertex() at the centre point.
# world_coords: render_mode world_vertex_coords, VERTEX is in world space going in, and the bend follows world x and z.
func _invariant_material(discard_bad: bool, world_coords := false, uses_time := false) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, cull_disabled%s;
varying vec3 posed_world;
void vertex() {
	VERTEX.y += 0.25 * sin(VERTEX.x * 6.0 + VERTEX.z * 2.0)%s;
	posed_world = %s;
}
void fragment() {
	vec3 shaded_world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float slope = fwidth(posed_world.x) + fwidth(posed_world.z);
	bool ok = distance(shaded_world, posed_world) < 0.03 && slope > 1e-5;
	%s
	ALBEDO = ok ? vec3(0.1, 0.8, 0.1) : vec3(0.9, 0.1, 0.1);
}
""" % [", world_vertex_coords" if world_coords else "", " + 0.0 * TIME" if uses_time else "",
			"VERTEX" if world_coords else "(MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz",
			"if (!ok) { discard; }" if discard_bad else ""]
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
		shape[i] += Vector3(0.0, 0.2 + 0.2 * shape[i].x, 0.1 * shape[i].x)
	var shape_arrays := []
	shape_arrays.resize(Mesh.ARRAY_MAX)
	shape_arrays[Mesh.ARRAY_VERTEX] = shape
	shape_arrays[Mesh.ARRAY_NORMAL] = arrays[Mesh.ARRAY_NORMAL]
	var mesh := ArrayMesh.new()
	mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED # the shape holds positions, not offsets
	mesh.add_blend_shape("lift")
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [shape_arrays])
	return mesh

# The grid's rest point on its middle line (pz = 0) at px.
static func _grid_rest(px: float) -> Vector3:
	return Vector3(px, 0.3 + 0.15 * px, 0.0)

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
func _grid_multimesh(at: Vector3, mesh: Mesh, m: Material, custom: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = 3
	for i in 3:
		var basis := Basis(Vector3.UP, deg_to_rad(12.0 * i - 12.0)).scaled(Vector3.ONE * (0.8 + 0.15 * i))
		var xform := Transform3D(basis, Vector3(0.1 * i, 0.5 * i, -1.6 * i))
		mm.set_instance_transform(i, xform)
		spots.push_back(_crest(Transform3D(Basis(), at) * xform, func(px: float) -> Vector3: return _grid_rest(px), false))
		if custom:
			mm.set_instance_custom_data(i, Color(i, 0, 0, 1))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.position = at
	mmi.material_override = m
	add_child(mmi)
	return mmi

# Screen x range (pixels) of a checked object's bounds, widened by the wave vertex() adds.
func _columns_of(g: GeometryInstance3D, width: int) -> Vector2i:
	var box := g.global_transform * g.get_aabb().grow(0.3)
	var lo := INF
	var hi := -INF
	for i in 8:
		var x := cam.unproject_position(box.get_endpoint(i)).x
		lo = min(lo, x)
		hi = max(hi, x)
	return Vector2i(clampi(int(lo), 0, width), clampi(int(hi), 0, width))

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

static func _hold_moved(t: Transform3D) -> Transform3D:
	return Transform3D(t.basis, t.origin + Vector3(0.4, 0.0, 0.0))

func _process(_d):
	frames += 1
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
				if k == 2:
					# Records 12 -> 16 floats with the same instance count, behind the resource's back.
					RenderingServer.multimesh_allocate_data(mm.get_rid(), 3, RenderingServer.MULTIMESH_TRANSFORM_3D, false, true)
					var buf := PackedFloat32Array()
					for i in 3:
						var t := xforms[i]
						buf.append_array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x, t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y,
								t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z, 2.0, 0.0, 0.0, 1.0])
					RenderingServer.multimesh_set_buffer(mm.get_rid(), buf)
				else:
					mm.set_instance_transform(1, xforms[1])
					if mm.use_custom_data:
						mm.set_instance_custom_data(1, Color(5, 0, 0, 1))
		if release and frames == 41:
			ProjectSettings.set_setting("rendering/pathtracing/dynamic_blas_max_operations", 2000)
	if frames == 1 and hide >= 0 and hide < checked.size():
		checked[hide].visible = false
	if frames == want:
		var img := get_viewport().get_texture().get_image()
		if shot != "":
			img.save_png(shot)
		var out := "PT-CHECK " + which
		for pr in probes:
			var c := img.get_pixel(int(pr.x * img.get_width()), int(pr.y * img.get_height()))
			out += " (%.3f %.3f %.3f)" % [c.r, c.g, c.b]
		var failed := false
		# Objects can share columns; each column range is judged on its own, so neighbours must not be red either.
		for g in checked:
			var col := _columns_of(g, img.get_width())
			var green := 0
			var bad := 0
			for y in img.get_height():
				for x in range(col.x, col.y):
					var c := img.get_pixel(x, y)
					if _is_class(c, 1):
						green += 1
					elif _is_class(c, 0) or (bad_blue and _is_class(c, 2)):
						bad += 1
			var ok := green >= min_green and bad * 100 < green + bad
			failed = failed or not ok
			out += " [x %d-%d green %d bad %d %s]" % [col.x, col.y, green, bad, "ok" if ok else "FAIL"]
		for p in spots:
			var c := cam.unproject_position(p)
			var green := 0
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var x := clampi(int(c.x) + dx, 0, img.get_width() - 1)
					var y := clampi(int(c.y) + dy, 0, img.get_height() - 1)
					if _is_class(img.get_pixel(x, y), 1):
						green += 1
			var ok := green >= 8 # a strip a few pixels wide seen from above; a lost instance shows none
			failed = failed or not ok
			if not ok:
				out += " [crest at (%d, %d) green %d/25 FAIL]" % [int(c.x), int(c.y), green]
		if not spots.is_empty():
			out += " [%d crests checked]" % spots.size()
		print(out)
		get_tree().quit(1 if failed else 0)

# Rewrites instance 0's record of each MultiMesh before the opaque pass, on the render thread, through the buffer RID:
# a write the MultiMesh's own storage never sees. Odd frames move the origin up 0.2 m, even frames put it back. Both
# halves are written when the buffer holds motion vectors (the current one is not known here).
class RecordWriter extends CompositorEffect:
	var multimeshes: Array[RID] = []
	var strides: Array[int] = []
	var records: Array[Transform3D] = []
	var sizes: Array[int] = []
	var count := 0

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
				t.origin.y += 0.2
			var row := PackedFloat32Array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x,
					t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y,
					t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z]).to_byte_array()
			var half := 3 * strides[i] * 4
			var at := 0
			while at + row.size() <= sizes[i]:
				rd.buffer_update(buffer, at, row.size(), row)
				at += half

extends RefCounted
# Pieces every case uses: the scene (orthographic camera at 100 px per world unit, a dark wall), climbing emitters, a
# column scan, and the two compositor effects that ask for motion vectors.

const PX_PER_UNIT := 100.0

static func make_scene(root: Node3D, traced: bool) -> WorldEnvironment:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.set("pathtracing_enabled", traced)
	env.set("pathtracing_denoiser", 0)
	env.set("pathtracing_samples_per_pixel", 4)
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = root.get_viewport().get_visible_rect().size.y / PX_PER_UNIT
	cam.position = Vector3(0, 0, 10)
	root.add_child(cam)
	var wall := MeshInstance3D.new()
	var wq := QuadMesh.new()
	wq.size = Vector2(40, 40)
	wq.material = unshaded(Color(0.1, 0.1, 0.1))
	wall.mesh = wq
	wall.position = Vector3(0, 0, -2)
	root.add_child(wall)
	return we

static func unshaded(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = c
	return m

static func climb_material(x: float, index_dx: float, y_start := -3.2) -> ShaderMaterial:
	var pm := ShaderMaterial.new()
	pm.shader = load("res://climb.gdshader")
	pm.set_shader_parameter("x", x)
	pm.set_shader_parameter("index_dx", index_dx)
	pm.set_shader_parameter("y_start", y_start)
	return pm

static func quad_mesh() -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(0.1, 0.1)
	q.material = unshaded(Color(1, 1, 1))
	return q

static func ribbon_mesh() -> RibbonTrailMesh:
	var rm := unshaded(Color(1, 1, 1))
	rm.use_particle_trails = true
	var ribbon := RibbonTrailMesh.new()
	ribbon.shape = RibbonTrailMesh.SHAPE_FLAT
	ribbon.size = 0.25
	ribbon.sections = 6
	ribbon.material = rm
	return ribbon

# A GPUParticles3D whose particles all start at once and climb 8 px per 60 Hz step; with trail, each draws a ribbon.
static func emitter(root: Node3D, amount: int, x: float, index_dx: float, trail: bool) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = 1000.0
	p.explosiveness = 1.0
	p.fixed_fps = 60
	p.interpolate = false
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-12, -12, -12), Vector3(24, 24, 24))
	p.process_material = climb_material(x, index_dx)
	if trail:
		p.trail_enabled = true
		p.trail_lifetime = 0.3
		p.draw_pass_1 = ribbon_mesh()
	else:
		p.draw_pass_1 = quad_mesh()
	root.add_child(p)
	return p

static func use_compositor(we: WorldEnvironment, effect: CompositorEffect) -> void:
	var comp := Compositor.new()
	var list: Array[CompositorEffect] = [effect]
	comp.compositor_effects = list
	we.compositor = comp

# The column x units right of the centre, in pixels.
static func column(img: Image, x_units: float) -> int:
	return img.get_width() / 2 + int(round(x_units * PX_PER_UNIT))

# The first lit row from the top in pixel column x, or -1.
static func top_edge(img: Image, x: int) -> int:
	for y in img.get_height():
		if img.get_pixel(x, y).r > 0.5:
			return y
	return -1

# The first and last lit rows in pixel column x, [-1, -1] when none.
static func span(img: Image, x: int) -> Array:
	var top := top_edge(img, x)
	if top < 0:
		return [-1, -1]
	var bottom := top
	for y in range(img.get_height() - 1, top, -1):
		if img.get_pixel(x, y).r > 0.5:
			bottom = y
			break
	return [top, bottom]

# A CompositorEffect that only asks for motion vectors, so particle records are double buffered; it changes nothing.
class MotionVectorsOnly extends CompositorEffect:
	func _init() -> void:
		needs_motion_vectors = true
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

	func _render_callback(_type: int, _data: RenderData) -> void:
		pass

# Asks for motion vectors and reads the velocity texture at (x, y0) in a small compute shader, into a storage buffer
# the case reads back after the frame (Forward+ only: Mobile's velocity pass needs an override target).
class VelocityProbe extends CompositorEffect:
	const GLSL := """#version 450
layout(local_size_x = 1, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D vel_tex;
layout(set = 0, binding = 1, std430) restrict writeonly buffer Out { vec2 data[]; } outb;
layout(push_constant, std430) uniform Params { int x; int y0; int pad0; int pad1; } p;
void main() {
	outb.data[0] = texelFetch(vel_tex, ivec2(p.x, p.y0), 0).xy;
}
"""
	var x := 0
	var y0 := -1
	var frame_marker := 0
	var written_marker := 0
	var error := ""
	var shader := RID()
	var pipeline := RID()
	var sampler := RID()
	var buffer := RID()

	func _init() -> void:
		needs_motion_vectors = true
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			var rd := RenderingServer.get_rendering_device()
			if rd == null:
				return
			for rid in [pipeline, shader, sampler, buffer]:
				if rid.is_valid():
					rd.free_rid(rid)

	func _setup(rd: RenderingDevice) -> bool:
		var src := RDShaderSource.new()
		src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
		src.source_compute = GLSL
		var spirv := rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			error = spirv.compile_error_compute
			return false
		shader = rd.shader_create_from_spirv(spirv)
		pipeline = rd.compute_pipeline_create(shader)
		sampler = rd.sampler_create(RDSamplerState.new())
		buffer = rd.storage_buffer_create(8)
		return shader.is_valid() and pipeline.is_valid()

	func _render_callback(_type: int, data: RenderData) -> void:
		if y0 < 0:
			return
		var rd := RenderingServer.get_rendering_device()
		if not pipeline.is_valid() and not _setup(rd):
			return
		var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
		if buffers == null:
			error = "no RenderSceneBuffersRD"
			return
		var vel := buffers.get_velocity_texture()
		if not vel.is_valid():
			error = "no velocity texture"
			return
		var u_tex := RDUniform.new()
		u_tex.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u_tex.binding = 0
		u_tex.add_id(sampler)
		u_tex.add_id(vel)
		var u_buf := RDUniform.new()
		u_buf.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u_buf.binding = 1
		u_buf.add_id(buffer)
		var uset := UniformSetCacheRD.get_cache(shader, 0, [u_tex, u_buf])
		var pc := PackedInt32Array([x, y0, 0, 0]).to_byte_array()
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, pipeline)
		rd.compute_list_bind_uniform_set(cl, uset, 0)
		rd.compute_list_set_push_constant(cl, pc, pc.size())
		rd.compute_list_dispatch(cl, 1, 1, 1)
		rd.compute_list_end()
		written_marker = frame_marker

	# The velocity read back after this frame, or null with the reason added to notes.
	func read(frame: int, notes: Array[String]) -> Variant:
		if written_marker != frame or not buffer.is_valid():
			notes.append("frame %d: the velocity probe did not run (marker %d, error '%s')" % [frame, written_marker, error])
			return null
		var d := RenderingServer.get_rendering_device().buffer_get_data(buffer).to_float32_array()
		if d.size() < 2:
			notes.append("frame %d: the velocity buffer read back empty" % frame)
			return null
		return Vector2(d[0], d[1])

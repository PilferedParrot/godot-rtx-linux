extends Node
# canvas: a 2D particle system made through RenderingServer, drawn by a canvas item in a SubViewport that renders only
# when asked. Motion vectors (a 3D compositor effect) are on at frame 2, when it is processed, and off at frame 5; the
# amount changes 1 -> 2 at frame 6 and it is processed again (frames 6 and 7) while the SubViewport is disabled. At
# frame 8 motion vectors come back on and the SubViewport renders once, with no process request before the particle
# update on that frame: the canvas draw is the first to need the records since the amount changed. On frames 9 to 12 the snapshot must show both
# particles' 20 px quads (particle 0 at (60, 100), particle 1 at (140, 100)).

const C = preload("res://common.gd")
const ONCE := 8
const CHECK := [9, 10, 11, 12]

var main: Node
var effect: CompositorEffect
var sv: SubViewport
var p := RID()
var q: QuadMesh
var pm: ShaderMaterial
var seen := {}          # frame -> [particle 0 lit, particle 1 lit]

func _ready() -> void:
	var we := C.make_scene(main, false)
	effect = C.MotionVectorsOnly.new()
	effect.needs_motion_vectors = false
	C.use_compositor(we, effect)
	sv = SubViewport.new()
	sv.size = Vector2i(200, 200)
	sv.transparent_bg = false
	sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	main.add_child(sv)
	var holder := Node2D.new()
	sv.add_child(holder)
	q = QuadMesh.new()
	q.size = Vector2(20, 20)
	pm = ShaderMaterial.new()
	pm.shader = load("res://climb.gdshader")
	pm.set_shader_parameter("x", 60.0)
	pm.set_shader_parameter("index_dx", 80.0)
	pm.set_shader_parameter("y_start", 100.0)
	p = RenderingServer.particles_create()
	RenderingServer.particles_set_mode(p, RenderingServer.PARTICLES_MODE_2D)
	RenderingServer.particles_set_amount(p, 1)
	RenderingServer.particles_set_lifetime(p, 1000.0)
	RenderingServer.particles_set_explosiveness_ratio(p, 1.0)
	RenderingServer.particles_set_fixed_fps(p, 60)
	RenderingServer.particles_set_interpolate(p, false)
	RenderingServer.particles_set_use_local_coordinates(p, false)
	RenderingServer.particles_set_custom_aabb(p, AABB(Vector3(-1000, -1000, -1000), Vector3(2000, 2000, 2000)))
	RenderingServer.particles_set_process_material(p, pm.get_rid())
	RenderingServer.particles_set_draw_passes(p, 1)
	RenderingServer.particles_set_draw_pass_mesh(p, 0, q.get_rid())
	RenderingServer.particles_set_emitting(p, true)
	RenderingServer.canvas_item_add_particles(holder.get_canvas_item(), p, RID())

func _exit_tree() -> void:
	if p.is_valid():
		RenderingServer.free_rid(p)

func step(f: int) -> void:
	match f:
		2:
			effect.needs_motion_vectors = true
			RenderingServer.particles_request_process(p)
		3, 4:
			RenderingServer.particles_request_process(p)
		5:
			effect.needs_motion_vectors = false
		6:
			RenderingServer.particles_set_amount(p, 2)
			RenderingServer.particles_request_process(p)
		7:
			RenderingServer.particles_request_process(p)
		ONCE:
			effect.needs_motion_vectors = true
			sv.render_target_update_mode = SubViewport.UPDATE_ONCE

func _lit(img: Image, cx: int, cy: int) -> bool:
	for y in range(cy - 4, cy + 5):
		for x in range(cx - 4, cx + 5):
			if img.get_pixel(x, y).r > 0.5:
				return true
	return false

func sample(f: int, _img: Image) -> void:
	if not f in CHECK:
		return
	var img := sv.get_texture().get_image()
	seen[f] = [_lit(img, 60, 100), _lit(img, 140, 100)]
	if f == CHECK[-1]:
		_finish()

func _finish() -> void:
	for f in CHECK:
		var s: Array = seen.get(f, [false, false])
		for i in 2:
			if not s[i]:
				main.fails.append("frame %d: no particle %d in the SubViewport snapshot" % [f, i])
	main.finish("seen=%s" % str(CHECK.map(func(f): return seen.get(f, [])) ).replace(" ", ""))

extends Node
# presim: a particle system made through RenderingServer and processed before it has an instance, then attached as
# motion vectors come on, without a process request on that frame. Particle 0 climbs in the centre column, particle 1
# one unit left (the amount goes 1 -> 2 at frame 6).
#   By default motion vectors are on at frame 2 and off at frame 5 (the records are made again, single, when the
#   amount changes at frame 6); with --first they are off until frame 8.
#   Processing is requested on frames 2, 3, 4, 6 and 7; at frame 8 motion vectors come on and the instance is attached.
# Both quads must be in their columns on every frame from 8 to 30.

const C = preload("res://common.gd")
const ATTACH := 8
const LAST := 30

var main: Node
var first := false
var effect: CompositorEffect
var p := RID()
var inst := RID()
var q: QuadMesh
var pm: ShaderMaterial
var rows := {}         # frame -> [particle 0, particle 1] top-edge rows

func _ready() -> void:
	first = main.flag("--first")
	var we := C.make_scene(main, main.traced)
	q = C.quad_mesh()
	pm = C.climb_material(0.0, -1.0, -1.0)
	p = RenderingServer.particles_create()
	RenderingServer.particles_set_mode(p, RenderingServer.PARTICLES_MODE_3D)
	RenderingServer.particles_set_amount(p, 1)
	RenderingServer.particles_set_lifetime(p, 1000.0)
	RenderingServer.particles_set_explosiveness_ratio(p, 1.0)
	RenderingServer.particles_set_fixed_fps(p, 60)
	RenderingServer.particles_set_interpolate(p, false)
	RenderingServer.particles_set_use_local_coordinates(p, false)
	RenderingServer.particles_set_custom_aabb(p, AABB(Vector3(-12, -12, -12), Vector3(24, 24, 24)))
	RenderingServer.particles_set_process_material(p, pm.get_rid())
	RenderingServer.particles_set_draw_passes(p, 1)
	RenderingServer.particles_set_draw_pass_mesh(p, 0, q.get_rid())
	RenderingServer.particles_set_emitting(p, true)
	effect = C.MotionVectorsOnly.new()
	effect.needs_motion_vectors = false
	C.use_compositor(we, effect)

func _exit_tree() -> void:
	if inst.is_valid():
		RenderingServer.free_rid(inst)
	if p.is_valid():
		RenderingServer.free_rid(p)

func step(f: int) -> void:
	match f:
		2:
			effect.needs_motion_vectors = not first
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
		ATTACH:
			effect.needs_motion_vectors = true
			inst = RenderingServer.instance_create2(p, main.get_world_3d().scenario)

func sample(f: int, img: Image) -> void:
	if f < ATTACH or f > LAST:
		return
	rows[f] = [C.top_edge(img, C.column(img, 0.0)), C.top_edge(img, C.column(img, -1.0))]
	if f == LAST:
		_finish()

func _finish() -> void:
	var missing := [[], []]
	for f in range(ATTACH, LAST + 1):
		var r: Array = rows.get(f, [-1, -1])
		for i in 2:
			if r[i] < 0:
				missing[i].append(f)
	for i in 2:
		if missing[i].size() > 0:
			main.fails.append("no particle %d quad on frames %s" % [i, str(missing[i]).replace(" ", "")])
	main.finish("%sdrawn=%d/%d" % ["first " if first else "", 2 * (LAST + 1 - ATTACH) - missing[0].size() - missing[1].size(),
			2 * (LAST + 1 - ATTACH)])

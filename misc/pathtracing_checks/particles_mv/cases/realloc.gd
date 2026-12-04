extends Node
# realloc: particles when motion vectors come into use after their records exist. Turning motion vectors on (index draw
# order) makes a single-size instance buffer again, doubled.
# By default motion vectors are turned off (frame 5), the particle amount changes 1 -> 2 (frame 10: the records are
# made again, now without motion vectors), and motion vectors come back on (frame 15): the records must be double
# buffered again before a draw reads a second half. Particle 0 climbs in the centre column, particle 1 one unit left.
#   --late      instead, one particle, motion vectors off from the start and turned on at frame 15
#   --velocity  (Forward+) read the velocity texture 5 px inside particle 0's quad on frames 60 to 63: previous UV minus
#               current UV, one step up the screen, (0, 8 / height). Zero there means the halves did not swap.
# Each particle's 0.1-unit quad must be in its column on every frame from 15 to 63, and particle 0's top edge must climb
# 8 px on each of the four steps from frame 59 to 63.

const C = preload("res://common.gd")
const FIRST := 60
const SAMPLES := 4
const STEP_PX := 8
const MV_ON := 15

var main: Node
var late := false
var velocity := false
var effect: CompositorEffect
var particles: GPUParticles3D
var edges := {}       # frame -> particle 0's top-edge row, -1 when none
var edges1 := {}      # frame -> particle 1's top-edge row, -1 when none
var vels := {}

func _ready() -> void:
	late = main.flag("--late")
	velocity = main.flag("--velocity")
	if velocity and RenderingServer.get_current_rendering_method() != "forward_plus":
		main.fails.append("--velocity needs Forward+")
	var we := C.make_scene(main, main.traced)
	particles = C.emitter(main, 1, 0.0, -1.0, false)
	effect = C.VelocityProbe.new() if velocity else C.MotionVectorsOnly.new()
	effect.needs_motion_vectors = not late
	C.use_compositor(we, effect)

func step(f: int) -> void:
	if f == 5 and not late:
		effect.needs_motion_vectors = false
	elif f == 10 and not late:
		particles.amount = 2
	elif f == MV_ON:
		effect.needs_motion_vectors = true
	if velocity:
		effect.frame_marker = f
		effect.x = int(main.get_viewport().get_visible_rect().size.x / 2)
		var prev: int = edges.get(f - 1, -1)
		effect.y0 = prev - STEP_PX + 5 if prev >= 0 and f >= FIRST else -1

func sample(f: int, img: Image) -> void:
	if f < MV_ON or f >= FIRST + SAMPLES:
		return
	edges[f] = C.top_edge(img, C.column(img, 0.0))
	edges1[f] = C.top_edge(img, C.column(img, -1.0))
	if velocity and f >= FIRST:
		var v: Variant = effect.read(f, main.notes)
		if v != null:
			vels[f] = v
	if f == FIRST + SAMPLES - 1:
		_finish(img.get_height())

func _finish(h: int) -> void:
	var fails: Array[String] = main.fails
	var missing := []
	var missing1 := []
	for f in range(MV_ON, FIRST + SAMPLES):
		if edges.get(f, -1) < 0:
			missing.append(f)
		if not late and edges1.get(f, -1) < 0:
			missing1.append(f)
	if missing.size() > 0:
		fails.append("no particle 0 quad on frames %s" % str(missing).replace(" ", ""))
	if missing1.size() > 0:
		fails.append("no particle 1 quad on frames %s" % str(missing1).replace(" ", ""))
	var steps := []
	for f in range(FIRST, FIRST + SAMPLES):
		var a: int = edges.get(f - 1, -1)
		var b: int = edges.get(f, -1)
		if a < 0 or b < 0:
			continue
		steps.append(a - b)
		if a - b != STEP_PX:
			fails.append("frame %d: the top edge climbed %d px, %d expected" % [f, a - b, STEP_PX])
	var want := float(STEP_PX) / h
	for f in vels:
		var v: Vector2 = vels[f]
		if not (abs(v.y - want) <= 0.1 * want and abs(v.x) <= 0.1 * want):
			fails.append("frame %d: velocity (%.5f, %.5f), (0, %.5f) expected within 10%%" % [f, v.x, v.y, want])
	if velocity and vels.size() != SAMPLES:
		fails.append("%d velocity samples read back, %d expected" % [vels.size(), SAMPLES])
	main.finish("%s%ssteps=%s velocities=%s" % ["late " if late else "", "velocity " if velocity else "",
			str(steps).replace(" ", ""), str(vels.values()).replace(" ", "")])

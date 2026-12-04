extends Node
# viewdepth: depth-sorted trails, two ribbons per emitter, particle 1 one unit right of particle 0, with motion vectors.
# A sorted trail copy must give each particle its own trail records.
#   Emitter A (x = -4) is in view-depth order from the start: on frames 29 to 33 both of its ribbons must be in their
#   columns at the same height, and from frame 30 to 33 climb 8 px per frame.
#   Emitters B (x = -1) and B2 (x = 2, made one frame later, so its halves swap out of step with B's) run in index
#   order and pause (speed scale 0) at frame 36; motion vectors go off at frame 40, so one of the two is left with its
#   second half current, and both switch to view-depth order at frame 44. A paused ribbon must not change: on frames 46
#   to 49 each of their four ribbons must cover the same rows as on frame 43, and the column halfway between the two
#   ribbons of each emitter must stay empty (a ribbon drawn from the other particle's records stretches across it).

const C = preload("res://common.gd")
const STEP_PX := 8
const PAUSE := 36
const MV_OFF := 40
const BEFORE := 43
const SWITCH := 44
const AFTER := [46, 47, 48, 49]
const A_FRAMES := [29, 30, 31, 32, 33]

var main: Node
var effect: CompositorEffect
var a: GPUParticles3D
var b: GPUParticles3D
var b2: GPUParticles3D
var a_edges := {}       # frame -> [ribbon 0, ribbon 1] top-edge rows
var before := {}        # column x -> [top, bottom] on frame BEFORE
var after_bad: Array[String] = []

func _ready() -> void:
	var we := C.make_scene(main, main.traced)
	a = _ribbons(-4.0)
	a.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	b = _ribbons(-1.0)
	effect = C.MotionVectorsOnly.new()
	C.use_compositor(we, effect)

func _ribbons(x: float) -> GPUParticles3D:
	var p := C.emitter(main, 2, x, 1.0, true)
	p.draw_order = GPUParticles3D.DRAW_ORDER_INDEX
	return p

func step(f: int) -> void:
	if f == 2:
		b2 = _ribbons(2.0)
	elif f == PAUSE:
		b.speed_scale = 0.0
		b2.speed_scale = 0.0
	elif f == MV_OFF:
		effect.needs_motion_vectors = false
	elif f == SWITCH:
		b.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
		b2.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH

func sample(f: int, img: Image) -> void:
	if f in A_FRAMES:
		a_edges[f] = [C.top_edge(img, C.column(img, -4.0)), C.top_edge(img, C.column(img, -3.0))]
	if f == BEFORE:
		for x in [-1.0, 0.0, 2.0, 3.0]:
			before[x] = C.span(img, C.column(img, x))
	if f in AFTER:
		for x in before:
			var s := C.span(img, C.column(img, x))
			if s != before[x]:
				after_bad.append("frame %d: the paused ribbon at x=%d covers rows %s, %s before the switch" % [f, x, str(s), str(before[x])])
		for x in [-0.5, 2.5]:
			var s := C.span(img, C.column(img, x))
			if s[0] >= 0:
				after_bad.append("frame %d: rows %s lit halfway between two paused ribbons (x=%.1f)" % [f, str(s), x])
	if f == AFTER[-1]:
		_finish()

func _finish() -> void:
	var fails: Array[String] = main.fails
	var steps := []
	for f in A_FRAMES:
		var e: Array = a_edges.get(f, [-1, -1])
		if e[0] < 0 or e[1] < 0:
			fails.append("frame %d: sorted emitter A: ribbon rows %s, both expected" % [f, str(e)])
		elif e[0] != e[1]:
			fails.append("frame %d: sorted emitter A: ribbons at rows %d and %d, the same expected" % [f, e[0], e[1]])
		if f > A_FRAMES[0] and a_edges.has(f - 1) and e[0] >= 0 and a_edges[f - 1][0] >= 0:
			var d: int = a_edges[f - 1][0] - e[0]
			steps.append(d)
			if d != STEP_PX:
				fails.append("frame %d: sorted emitter A climbed %d px, %d expected" % [f, d, STEP_PX])
	for x in before:
		if before[x][0] < 0:
			fails.append("frame %d: no paused ribbon at x=%d before the switch" % [BEFORE, x])
	fails.append_array(after_bad)
	main.finish("steps=%s before=%s" % [str(steps).replace(" ", ""), str(before.values()).replace(" ", "")])

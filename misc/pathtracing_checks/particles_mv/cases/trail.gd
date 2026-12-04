extends Node
# trail: a ribbon (RibbonTrailMesh, 7 trail bind poses) on a particle that climbs 8 px per frame in the centre column.
# A trail draw that ignores which half is current draws last frame's trail every other frame, so its leading edge moves
# 16 px, then 0. A second emitter with no trail runs the same climb 1 unit to the right and draws a 0.1-unit quad: a
# draw without trails reads the current records, and the ribbon's leading edge is at the head particle's height, so
# on each sampled frame the ribbon's edge must be REF_LAG_PX (half the quad) below the quad's top edge. A trail one
# frame behind would be 13 px below.
#   --mv        a CompositorEffect with needs_motion_vectors (records double buffered)
#   --velocity  (Forward+) the effect also reads the velocity texture 5 px inside the ribbon's leading edge on frames
#               60 to 63: previous UV minus current UV, one step up the screen, (0, 8 / height)
#   --realloc   (with --mv) motion vectors off at frame 5, both emitters' amounts 1 -> 2 at frame 10 (the records are
#               made again without motion vectors), motion vectors back on at frame 15; particle 1 of each emitter
#               climbs 1.5 units left of particle 0 and is held to the same lag
# The leading edge must climb 8 px on each of the four steps from frame 59 to 63, with the lag above on frames 59 to 63.

const C = preload("res://common.gd")
const FIRST := 60              # well past the trail's fill (trail_lifetime 0.3 s = 18 frames)
const SAMPLES := 4
const STEP_PX := 8
const REF_LAG_PX := 5
const DX1 := -1.5              # particle 1's offset from particle 0

var main: Node
var mv := false
var velocity := false
var realloc := false
var effect: CompositorEffect = null
var trail: GPUParticles3D
var ref: GPUParticles3D
var edges := {}                # frame -> [ribbon 0, quad 0, ribbon 1, quad 1] top-edge rows, -1 when none
var vels := {}

func _ready() -> void:
	mv = main.flag("--mv") or main.flag("--velocity")
	velocity = main.flag("--velocity")
	realloc = main.flag("--realloc")
	if realloc and not mv:
		main.fails.append("--realloc needs --mv")
	if velocity and RenderingServer.get_current_rendering_method() != "forward_plus":
		main.fails.append("--velocity needs Forward+")
	var we := C.make_scene(main, main.traced)
	trail = C.emitter(main, 1, 0.0, DX1, true)
	ref = C.emitter(main, 1, 1.0, DX1, false)
	if mv:
		effect = C.VelocityProbe.new() if velocity else C.MotionVectorsOnly.new()
		C.use_compositor(we, effect)

func step(f: int) -> void:
	if realloc and effect != null:
		if f == 5:
			effect.needs_motion_vectors = false
		elif f == 10:
			trail.amount = 2
			ref.amount = 2
		elif f == 15:
			effect.needs_motion_vectors = true
	if velocity:
		effect.frame_marker = f
		effect.x = int(main.get_viewport().get_visible_rect().size.x / 2)
		var prev: int = edges[f - 1][0] if edges.has(f - 1) else -1
		effect.y0 = prev - STEP_PX + 5 if prev >= 0 and f >= FIRST else -1

func sample(f: int, img: Image) -> void:
	if f < FIRST - 1 or f >= FIRST + SAMPLES:
		return
	edges[f] = [C.top_edge(img, C.column(img, 0.0)), C.top_edge(img, C.column(img, 1.0)),
			C.top_edge(img, C.column(img, DX1)), C.top_edge(img, C.column(img, 1.0 + DX1))]
	if velocity and f >= FIRST:
		var v: Variant = effect.read(f, main.notes)
		if v != null:
			vels[f] = v
	if f == FIRST + SAMPLES - 1:
		_finish(img.get_height())

func _finish(h: int) -> void:
	var fails: Array[String] = main.fails
	var steps := []
	var lags := []
	for f in range(FIRST - 1, FIRST + SAMPLES):
		var e: Array = edges[f]
		for i in (2 if realloc else 1):
			var r: int = e[2 * i]
			var q: int = e[2 * i + 1]
			if r < 0:
				fails.append("frame %d: no ribbon %d" % [f, i])
			if q < 0:
				fails.append("frame %d: no reference quad %d" % [f, i])
			if r >= 0 and q >= 0:
				lags.append(r - q)
				if r - q != REF_LAG_PX:
					fails.append("frame %d: ribbon %d's leading edge is %d px below its reference quad's top, %d expected" % [f, i, r - q, REF_LAG_PX])
	for f in range(FIRST, FIRST + SAMPLES):
		var a: int = edges[f - 1][0]
		var b: int = edges[f][0]
		if a < 0 or b < 0:
			continue
		steps.append(a - b)
		if a - b != STEP_PX:
			fails.append("frame %d: the leading edge climbed %d px, %d expected" % [f, a - b, STEP_PX])
	var want := float(STEP_PX) / h
	for f in vels:
		var v: Vector2 = vels[f]
		if not (abs(v.y - want) <= 0.1 * want and abs(v.x) <= 0.1 * want):
			fails.append("frame %d: velocity (%.5f, %.5f), (0, %.5f) expected within 10%%" % [f, v.x, v.y, want])
	if velocity and vels.size() != SAMPLES:
		fails.append("%d velocity samples read back, %d expected" % [vels.size(), SAMPLES])
	main.finish("%s%s%ssteps=%s lags=%s velocities=%s" % ["mv " if mv else "", "velocity " if velocity else "",
			"realloc " if realloc else "", str(steps).replace(" ", ""), str(lags).replace(" ", ""),
			str(vels.values()).replace(" ", "")])

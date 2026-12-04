extends Node3D
# Particles under motion vectors. With motion vectors on, a particle system's records are double buffered (index draw
# order) and each frame's draw reads one half. Each case is a script in cases/ (what it shows is at its top):
#   godot --path misc/pathtracing_checks/particles_mv --fixed-fps 60 -- --case=<realloc|trail|viewdepth|presim|canvas>
#               --expect=<forward_plus|mobile> [--traced] [case flags]
#   --expect    the rendering method the run must be on
#   --traced    the path tracer draws (the device must support ray tracing pipelines)
# Prints one line starting "PT-CHECK particles_mv <case>"; exits 0 or 1. A run that has not finished by frame 120 fails.

const C = preload("res://common.gd")
const LAST_FRAME := 120

var traced := false
var args: PackedStringArray
var frames := 0
var notes: Array[String] = []
var fails: Array[String] = []
var case_name := ""
var case_node: Node
var finished := false

func _ready() -> void:
	args = OS.get_cmdline_user_args()
	traced = args.has("--traced")
	var expect := ""
	for a in args:
		if a.begins_with("--expect="):
			expect = a.trim_prefix("--expect=")
		elif a.begins_with("--case="):
			case_name = a.trim_prefix("--case=")
	var method := RenderingServer.get_current_rendering_method()
	if method != expect:
		fails.append("rendering method %s, %s expected" % [method, expect])
	if traced and not RenderingServer.get_rendering_device().has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE):
		fails.append("--traced on a device without ray tracing pipelines")
	if not case_name in ["realloc", "trail", "viewdepth", "presim", "canvas"]:
		print("FAIL: unknown --case=%s" % case_name)
		print("PT-CHECK particles_mv %s verdict=FAIL" % case_name)
		finished = true
		get_tree().quit(1)
		return
	case_node = load("res://cases/%s.gd" % case_name).new()
	case_node.main = self
	add_child(case_node)
	RenderingServer.frame_post_draw.connect(_on_post_draw)

func flag(name: String) -> bool:
	return args.has(name)

func _process(_delta: float) -> void:
	if finished:
		return
	frames += 1
	if frames > LAST_FRAME:   # the case never finished: a callback stopped early
		fails.append("no result by frame %d" % frames)
		finish("")
		return
	case_node.step(frames)

func _on_post_draw() -> void:
	if finished or case_node == null:
		return
	case_node.sample(frames, get_viewport().get_texture().get_image())

# Prints the result line and quits; details is the case's own summary.
func finish(details: String) -> void:
	if finished:
		return
	finished = true
	for n in notes:
		print("particles_mv: " + n)
	for m in fails:
		print("FAIL: " + m)
	print("PT-CHECK particles_mv %s %s %s %s verdict=%s" % [case_name, RenderingServer.get_current_rendering_method(),
			"traced" if traced else "raster", details, "FAIL" if fails.size() > 0 else "PASS"])
	get_tree().quit(1 if fails.size() > 0 else 0)

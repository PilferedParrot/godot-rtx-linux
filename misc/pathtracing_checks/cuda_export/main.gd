extends Node
# The Godot half of cuda_check.py (run that, not this): a storage buffer made with BUFFER_CREATION_EXTERNAL_MEMORY_BIT
# holds 4096 uints, i * 3 + 1. Its memory's file descriptor and size are printed for the parent process to import into
# CUDA; once the parent has written i * 7 + 5 through CUDA and touched the file given as --written=<path>, the buffer is
# read back here, and CUDA-EXPORT PASS or FAIL printed.
const COUNT := 4096
var rd: RenderingDevice
var buffer := RID()
var written := ""
var waited := 0

func _ready():
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--written="): written = a.substr(10)
	rd = RenderingServer.get_rendering_device()
	var data := PackedInt32Array()
	data.resize(COUNT)
	for i in COUNT:
		data[i] = i * 3 + 1
	buffer = rd.storage_buffer_create(COUNT * 4, data.to_byte_array(), 0, RenderingDevice.BUFFER_CREATION_EXTERNAL_MEMORY_BIT)
	var fd := rd.buffer_get_external_memory_fd(buffer)
	var size := rd.buffer_get_external_memory_size(buffer)
	print("CUDA-EXPORT pid %d fd %d size %d" % [OS.get_process_id(), fd, size])
	if fd < 0:
		print("CUDA-EXPORT FAIL no file descriptor")
		get_tree().quit(1)

func _process(_d):
	if not buffer.is_valid():
		return
	waited += 1
	if not FileAccess.file_exists(written):
		if waited > 3000:
			print("CUDA-EXPORT FAIL the parent never wrote")
			get_tree().quit(1)
		return
	var back := rd.buffer_get_data(buffer).to_int32_array()
	var wrong := 0
	for i in COUNT:
		if back[i] != i * 7 + 5:
			wrong += 1
	print("CUDA-EXPORT %s %d of %d uints as CUDA wrote them" % ["PASS" if wrong == 0 else "FAIL", COUNT - wrong, COUNT])
	rd.free_rid(buffer)
	buffer = RID()
	get_tree().quit(0 if wrong == 0 else 1)

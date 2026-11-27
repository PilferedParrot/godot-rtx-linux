#!/usr/bin/env python3
"""Checks RenderingDevice.buffer_get_external_memory_fd() against CUDA, with nothing but the NVIDIA driver's libcuda.

    python3 -I cuda_check.py <godot binary> [godot args...]

Runs Godot on misc/pathtracing_checks/cuda_export as a child, takes the exported descriptor out of it (pidfd_getfd,
Linux 5.6+; a parent may take a child's descriptor under Yama ptrace_scope 1), imports it with cuImportExternalMemory,
reads the buffer through CUDA (it must be what Godot uploaded, i * 3 + 1), writes i * 7 + 5, and lets Godot read it
back. CUDA takes device 0: give the process only the GPU Godot draws on (LINUX_PATHTRACING.md, "Two NVIDIA GPUs").
Exit 0 on PASS.
"""
import ctypes
import os
import subprocess
import sys
import tempfile

COUNT = 4096
SYS_PIDFD_OPEN = 434
SYS_PIDFD_GETFD = 438


class HandleDesc(ctypes.Structure):  # CUDA_EXTERNAL_MEMORY_HANDLE_DESC
    _fields_ = [("type", ctypes.c_int), ("_pad", ctypes.c_int), ("handle", ctypes.c_byte * 16),
                ("size", ctypes.c_ulonglong), ("flags", ctypes.c_uint), ("reserved", ctypes.c_uint * 16)]


class BufferDesc(ctypes.Structure):  # CUDA_EXTERNAL_MEMORY_BUFFER_DESC
    _fields_ = [("offset", ctypes.c_ulonglong), ("size", ctypes.c_ulonglong), ("flags", ctypes.c_uint),
                ("reserved", ctypes.c_uint * 16)]


def check(cu, name, result):
    if result != 0:
        raise SystemExit(f"CUDA-EXPORT FAIL {name} returned {result}")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    written = os.path.join(tempfile.mkdtemp(prefix="cuda-export-"), "written")
    # HandleDesc: the union starts at offset 8 (its members hold pointers), so the int fd is not right after type.
    assert HandleDesc.size.offset == 24 and ctypes.sizeof(HandleDesc) == 104 and ctypes.sizeof(BufferDesc) == 88
    godot = subprocess.Popen([sys.argv[1], "--path", here] + sys.argv[2:] + ["--", f"--written={written}"],
                             stdout=subprocess.PIPE, text=True, bufsize=1)
    line = ""
    for line in godot.stdout:
        print(line, end="")
        if line.startswith("CUDA-EXPORT"):
            break
    parts = line.split()
    if len(parts) < 7 or parts[1] != "pid":
        godot.kill()
        raise SystemExit("CUDA-EXPORT FAIL no descriptor line from Godot")
    pid, child_fd, size = int(parts[2]), int(parts[4]), int(parts[6])
    libc = ctypes.CDLL(None, use_errno=True)
    pidfd = libc.syscall(SYS_PIDFD_OPEN, pid, 0)
    fd = libc.syscall(SYS_PIDFD_GETFD, pidfd, child_fd, 0) if pidfd >= 0 else -1
    if fd < 0:
        godot.kill()
        raise SystemExit(f"CUDA-EXPORT FAIL pidfd_getfd: {os.strerror(ctypes.get_errno())}")

    cu = ctypes.CDLL("libcuda.so.1")
    check(cu, "cuInit", cu.cuInit(0))
    device = ctypes.c_int()
    check(cu, "cuDeviceGet", cu.cuDeviceGet(ctypes.byref(device), 0))
    name = ctypes.create_string_buffer(256)
    cu.cuDeviceGetName(name, 256, device)
    print(f"CUDA device 0: {name.value.decode()}")
    context = ctypes.c_void_p()
    check(cu, "cuCtxCreate", cu.cuCtxCreate_v2(ctypes.byref(context), 0, device))
    desc = HandleDesc()
    desc.type = 1  # CU_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD; CUDA owns fd once the import succeeds.
    ctypes.memmove(ctypes.addressof(desc) + 8, ctypes.byref(ctypes.c_int(fd)), 4)
    desc.size = size
    desc.flags = 1  # CUDA_EXTERNAL_MEMORY_DEDICATED
    memory = ctypes.c_void_p()
    check(cu, "cuImportExternalMemory", cu.cuImportExternalMemory(ctypes.byref(memory), ctypes.byref(desc)))
    bdesc = BufferDesc()
    bdesc.offset = 0
    bdesc.size = COUNT * 4
    device_ptr = ctypes.c_ulonglong()
    check(cu, "cuExternalMemoryGetMappedBuffer", cu.cuExternalMemoryGetMappedBuffer(ctypes.byref(device_ptr), memory, ctypes.byref(bdesc)))
    host = (ctypes.c_uint * COUNT)()
    check(cu, "cuMemcpyDtoH", cu.cuMemcpyDtoH_v2(host, device_ptr, COUNT * 4))
    uploaded = sum(1 for i in range(COUNT) if host[i] == i * 3 + 1)
    print(f"CUDA read {uploaded} of {COUNT} uints as Godot uploaded them")
    for i in range(COUNT):
        host[i] = i * 7 + 5
    check(cu, "cuMemcpyHtoD", cu.cuMemcpyHtoD_v2(device_ptr, host, COUNT * 4))
    check(cu, "cuCtxSynchronize", cu.cuCtxSynchronize())
    open(written, "w").close()
    passed = False
    for line in godot.stdout:
        print(line, end="")
        passed = passed or line.startswith("CUDA-EXPORT PASS")
    godot.wait()
    cu.cuMemFree_v2(device_ptr)
    cu.cuDestroyExternalMemory(memory)
    cu.cuCtxDestroy_v2(context)
    ok = passed and uploaded == COUNT
    print("CUDA-EXPORT CHECK " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

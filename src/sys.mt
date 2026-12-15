## Linux ABI wrappers with Milk Tea types.
##
## `StatVfs` mirrors glibc's `struct statvfs` on 64-bit Linux.  The exact
## trailing fields matter because the kernel writes the whole struct; the
## compiler pads the final `int` array to the same 120-byte size.

import c.linux as linux

public struct StatVfs:
    f_bsize: ulong
    f_frsize: ulong
    f_blocks: ulong
    f_bfree: ulong
    f_bavail: ulong
    f_files: ulong
    f_ffree: ulong
    f_favail: ulong
    f_fsid: ulong
    f_flag: ulong
    f_namemax: ulong
    f_type: uint
    spare0: int
    spare1: int
    spare2: int
    spare3: int
    spare4: int

public struct FileSystem:
    total: ulong
    free: ulong
    available: ulong
    ok: bool


## Query capacity for `path`.  A failed statvfs is a zeroed, `ok = false`
## result rather than an error value: a monitor should show the other mounts
## when one is stale or permission-denied.
public function filesystem_for(path: str) -> FileSystem:
    var buffer = zero[StatVfs]
    var path_buffer: str_buffer[512]
    path_buffer.assign(path)
    let raw = unsafe: ptr[void]<-ptr_of(buffer)
    if linux.statvfs(path_buffer.as_cstr(), raw) != 0:
        return FileSystem(total = 0, free = 0, available = 0, ok = false)
    let block_size = if buffer.f_frsize > 0: buffer.f_frsize else: buffer.f_bsize
    return FileSystem(
        total = buffer.f_blocks * block_size,
        free = buffer.f_bfree * block_size,
        available = buffer.f_bavail * block_size,
        ok = true,
    )


## Send a POSIX signal.  Returns true when the kernel accepted it.
public function send_signal(pid: int, signal: int) -> bool:
    if pid <= 0:
        return false
    return linux.kill(pid, signal) == 0

public const SIGNAL_HUP: int = 1
public const SIGNAL_INT: int = 2
public const SIGNAL_TERM: int = 15
public const SIGNAL_CONT: int = 18
public const SIGNAL_STOP: int = 19
public const SIGNAL_KILL: int = 9


public function page_size() -> ulong:
    let value = linux.getpagesize()
    if value <= 0:
        return 4096
    return ulong<-value


## `sysconf(_SC_CLK_TCK)`.  glibc's constant is 2; anything else is a kernel
## TopTea does not target.  The fallback is the historical 100 Hz.
public function clock_ticks() -> ulong:
    let value = linux.sysconf(2)
    if value <= 0:
        return 100
    return ulong<-value


## Read a small `/proc` or `/sys` file without libuv or a heap allocation.
## Returns the number of bytes read, or 0 on failure.  The caller-owned buffer
## is not NUL-terminated; build a `str` from the returned length.
public function read_file(path: str, buffer: ptr[char], capacity: ptr_uint) -> ptr_uint:
    if capacity == 0:
        return 0
    var path_buffer: str_buffer[512]
    path_buffer.assign(path)
    let fd = linux.open(path_buffer.as_cstr(), 0)
    if fd < 0:
        return 0
    var used: ptr_uint = 0
    while used < capacity:
        let remaining = capacity - used
        let destination = unsafe: buffer + used
        let got = linux.pread(fd, unsafe: ptr[void]<-destination, remaining, long<-used)
        if got <= 0:
            break
        used += ptr_uint<-got
    let _ = linux.close(fd)
    return used

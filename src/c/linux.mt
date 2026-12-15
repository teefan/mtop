## The only raw C surface TopTea needs beyond std/c.
##
## `statvfs` fills a caller-owned buffer whose layout is declared in `sys.mt`.
## The buffer is passed as `ptr[void]` so the C compiler does not see a second
## incompatible struct type; the bytes are identical on Linux.
external

include "sys/statvfs.h"
include "signal.h"
include "unistd.h"
include "fcntl.h"


external function statvfs(path: cstr, buffer: ptr[void]) -> int
external function kill(pid: int, signal: int) -> int
external function getpagesize() -> int
external function open(path: cstr, mode_flags: int) -> int
external function pread(fd: int, buffer: ptr[void], count: ptr_uint, offset: long) -> ptr_int
external function close(fd: int) -> int
external function sysconf(name: int) -> long

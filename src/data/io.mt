## File helpers that turn `Result` into the two cases a monitor actually uses.
##
## A failed `/proc` read is never fatal: hardware disappears (batteries, GPUs),
## permissions differ, and a container may hide a file.  The caller gets `none`
## and the UI hides that field.

import std.fs as fs
import std.string as string
import std.vec as vec


## Read a whole file as owned text.  The caller releases it.
public function read_text(path: str) -> Option[string.String]:
    match fs.read_text(path):
        Result.success as payload:
            return Option[string.String].some(value = payload.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none


## Read the first line only.  Cheaper than keeping a multi-megabyte `cpuinfo`.
public function read_first_line(path: str) -> Option[string.String]:
    match read_text(path):
        Option.none:
            return Option[string.String].none
        Option.some as payload:
            var page = payload.value
            var stop: ptr_uint = 0
            let page_text = page.as_str()
            while stop < page_text.len and page_text.byte_at(stop) != 10:
                stop += 1
            if stop == page.len():
                return Option[string.String].some(value = page)
            var line = string.String.with_capacity(stop)
            line.append(page_text[0..stop])
            page.release()
            return Option[string.String].some(value = line)


## True when a directory exists.  Kept separate so callers do not need fs.
public function directory_exists(path: str) -> bool:
    return fs.is_directory(path)


public function file_exists(path: str) -> bool:
    return fs.is_file(path)


## List one directory's entry names.  The caller releases every name and the
## vector.  `none` means the directory could not be read at all; an empty
## vector is a readable but empty directory.
public function list_names(path: str) -> Option[vec.Vec[string.String]]:
    match fs.list_entries_lossy(path):
        Result.success as payload:
            let entries = payload.value
            return Option[vec.Vec[string.String]].some(value = entries.values)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[vec.Vec[string.String]].none


public function release_names(names: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < names.len():
        match names.at(index):
            Option.some as payload:
                var name = payload.value
                name.release()
            Option.none:
                pass
        index += 1
    names.release()

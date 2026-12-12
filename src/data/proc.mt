## Process collection, CPU deltas, sorting, tree rows, and the inspector.
##
## Strings are cached per PID.  A steady-state refresh reads only
## `/proc/<pid>/stat` for each process; `comm`, `cmdline`, and `status` are read
## when the PID first appears.  That is the difference between a 4 ms sample and
## a 40 ms sample on a busy desktop.

import data.io as io
import data.parse as parse
import std.fs as fs
import std.string as string
import std.vec as vec
import sys

public enum ProcSort: int
    cpu = 0
    memory = 1
    pid = 2
    name = 3
    user = 4
    threads = 5
    state = 6

public struct Process:
    pid: int
    ppid: int
    name: string.String
    cmd: string.String
    user: string.String
    uid: int
    state: ubyte
    nice: int
    threads: int
    cpu_ticks: ulong
    previous_cpu_ticks: ulong
    start_ticks: ulong
    rss_bytes: ulong
    cpu_percent: float
    seen: bool
    collapsed: bool

public struct ProcStat:
    state: ubyte
    ppid: int
    cpu_ticks: ulong
    nice: int
    threads: int
    start_ticks: ulong
    rss_pages: ulong

public struct ProcRow:
    pid: int
    depth: int
    has_children: bool

public struct UserEntry:
    uid: int
    name: string.String

public struct ProcDetails:
    valid: bool
    pid: int
    ppid: int
    uid: int
    user: string.String
    name: string.String
    cmd: string.String
    exe: string.String
    state: ubyte
    nice: int
    threads: int
    vm_rss: ulong
    vm_size: ulong
    io_read: ulong
    io_write: ulong
    started_seconds_ago: ulong
    cpu_percent: float


extending ProcDetails:
    public static function empty() -> ProcDetails:
        return ProcDetails(
            valid = false,
            pid = 0,
            ppid = 0,
            uid = 0,
            user = string.String.create(),
            name = string.String.create(),
            cmd = string.String.create(),
            exe = string.String.create(),
            state = '?',
            nice = 0,
            threads = 0,
            vm_rss = 0,
            vm_size = 0,
            io_read = 0,
            io_write = 0,
            started_seconds_ago = 0,
            cpu_percent = 0.0,
        )

    public editable function release() -> void:
        this.user.release()
        this.name.release()
        this.cmd.release()
        this.exe.release()


## Parse `/proc/<pid>/stat` around the last `)`.  Field numbers after the
## command are kernel-defined: 0 state, 1 ppid, 11 utime, 12 stime, 16 nice,
## 17 threads, 19 starttime, 21 rss pages.
public function parse_proc_stat(text: str) -> Option[ProcStat]:
    let close = parse.rfind_byte(text, ')') else:
        return Option[ProcStat].none
    if close + 2 >= text.len:
        return Option[ProcStat].none
    var words = parse.Words.create(text[close + 1..text.len])
    var tokens = zero[array[str, 24]]
    var count: int = 0
    while count < 24:
        match words.next():
            Option.some as token:
                tokens[count] = token.value
            Option.none:
                break
        count += 1
    if count < 22 or tokens[0].len == 0:
        return Option[ProcStat].none
    return Option[ProcStat].some(value = ProcStat(
        state = tokens[0].byte_at(0),
        ppid = parse.parse_int(tokens[1]),
        cpu_ticks = parse.parse_ulong(tokens[11]) + parse.parse_ulong(tokens[12]),
        nice = parse.parse_int(tokens[16]),
        threads = parse.parse_int(tokens[17]),
        start_ticks = parse.parse_ulong(tokens[19]),
        rss_pages = parse.parse_ulong(tokens[21]),
    ))

public struct ProcState:
    processes: vec.Vec[Process]
    users: vec.Vec[UserEntry]
    users_loaded: bool
    previous_total_ticks: ulong
    last_total_ticks: ulong
    last_count: int
    sample_count: ptr_uint
    ignored_pid: int


extending ProcState:
    public static function create() -> ProcState:
        return ProcState(
            processes = vec.Vec[Process].create(),
            users = vec.Vec[UserEntry].create(),
            users_loaded = false,
            previous_total_ticks = 0,
            last_total_ticks = 0,
            last_count = 0,
            sample_count = 0,
            ignored_pid = 0,
        )

    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.processes.len():
            match this.processes.at(index):
                Option.some as payload:
                    var process = payload.value
                    release_process(ref_of(process))
                Option.none:
                    pass
            index += 1
        this.processes.release()
        this.release_users()

    editable function release_users() -> void:
        var index: ptr_uint = 0
        while index < this.users.len():
            match this.users.at(index):
                Option.some as payload:
                    var entry = payload.value
                    entry.name.release()
                Option.none:
                    pass
            index += 1
        this.users.release()

    public editable function refresh(
        total_ticks: ulong,
        core_count: int,
        page_size: ulong,
        ignore_pid: int,
    ) -> void:
        this.ignored_pid = ignore_pid
        if not this.users_loaded:
            this.load_users()
        var delta: double = 0.0
        if this.sample_count > 0 and total_ticks > this.previous_total_ticks:
            delta = (total_ticks - this.previous_total_ticks)
        if delta < 1.0:
            delta = 1.0
        let cores = if core_count > 0: core_count else: 1

        match io.list_names("/proc"):
            Option.none:
                pass
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as entry:
                            let name = entry.value.as_str()
                            if name.len > 0 and is_digit(name.byte_at(0)):
                                let pid = parse.parse_int(name)
                                if pid > 0 and pid != this.ignored_pid:
                                    this.ensure_process(pid, page_size)
                        Option.none:
                            pass
                    index += 1

        var index: ptr_uint = 0
        while index < this.processes.len():
            let pointer = this.processes.get(index) else:
                index += 1
                continue
            unsafe:
                read(pointer).seen = false
            index += 1

        index = 0
        while index < this.processes.len():
            this.refresh_at(index, delta, cores, page_size)
            index += 1

        this.remove_dead()
        this.previous_total_ticks = total_ticks
        this.last_total_ticks = total_ticks
        this.last_count = int<-this.processes.len()
        this.sample_count += 1

    ## First pass: add every PID that is not in the vector yet.  A process that
    ## disappears between the two directory scans is skipped by the second pass.
    editable function ensure_process(pid: int, page_size: ulong) -> void:
        if this.index_of(pid) >= 0:
            return
        var process = Process(
            pid = pid,
            ppid = 0,
            name = string.String.create(),
            cmd = string.String.create(),
            user = string.String.create(),
            uid = 0,
            state = '?',
            nice = 0,
            threads = 0,
            cpu_ticks = 0,
            previous_cpu_ticks = 0,
            start_ticks = 0,
            rss_bytes = 0,
            cpu_percent = 0.0,
            seen = false,
            collapsed = false,
        )
        if not load_identity(ref_of(process), ref_of(this.users), page_size):
            release_process(ref_of(process))
            return
        this.processes.push(process)

    ## Second pass: reread only `stat` and compute the delta.
    editable function refresh_at(
        index: ptr_uint,
        delta: double,
        cores: int,
        page_size: ulong,
    ) -> void:
        let pointer = this.processes.get(index) else:
            return
        var process = unsafe: read(pointer)
        let pid = process.pid
        var path_buffer: str_buffer[64]
        path_buffer.assign_format(f"/proc/#{pid}/stat")
        var raw = zero[array[char, 1024]]
        let length = sys.read_file(
            path_buffer.as_str(), ptr_of(raw[0]), raw.as_span().len
        )
        if length == 0:
            return
        let text = unsafe: str(data = ptr_of(raw[0]), len = length)
        match parse_proc_stat(text):
            Option.none:
                return
            Option.some as parsed:
                let stat = parsed.value
                process.ppid = stat.ppid
                process.state = stat.state
                process.nice = stat.nice
                process.threads = stat.threads
                process.start_ticks = stat.start_ticks
                process.rss_bytes = stat.rss_pages * page_size
                process.previous_cpu_ticks = process.cpu_ticks
                process.cpu_ticks = stat.cpu_ticks
                var ticks: double = 0.0
                if process.cpu_ticks > process.previous_cpu_ticks:
                    ticks = (process.cpu_ticks - process.previous_cpu_ticks)
                process.cpu_percent = float<-(
                    ticks * 100.0 * cores / delta
                )
                let maximum = cores * 100.0
                if process.cpu_percent > maximum:
                    process.cpu_percent = maximum
                process.seen = true
                unsafe:
                    read(pointer) = process

    editable function take_process(index: ptr_uint) -> Process:
        let pointer = this.processes.get(index) else:
            fatal(c"proc index out of range")
        unsafe:
            return read(pointer)

    function index_of(pid: int) -> int:
        var index: ptr_uint = 0
        while index < this.processes.len():
            match this.processes.at(index):
                Option.some as payload:
                    if payload.value.pid == pid:
                        return int<-index
                Option.none:
                    pass
            index += 1
        return -1

    editable function remove_dead() -> void:
        var index: ptr_uint = 0
        while index < this.processes.len():
            var dead = false
            match this.processes.at(index):
                Option.some as payload:
                    let process = payload.value
                    dead = not process.seen or process.pid == this.ignored_pid
                Option.none:
                    dead = true
            if dead:
                match this.processes.swap_remove(index):
                    Option.some as payload:
                        var process = payload.value
                        release_process(ref_of(process))
                    Option.none:
                        pass
            else:
                index += 1

    editable function load_users() -> void:
        this.users_loaded = true
        match io.read_text("/etc/passwd"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                var lines = parse.Lines.create(page.as_str())
                while true:
                    match lines.next():
                        Option.none:
                            break
                        Option.some as line:
                            this.consider_user(line.value)

    editable function consider_user(line: str) -> void:
        let first = parse.find(line, ":") else:
            return
        let rest = line[first + 1..line.len]
        let second = parse.find(rest, ":") else:
            return
        let after_uid = rest[second + 1..rest.len]
        let third = parse.find(after_uid, ":") else:
            return
        let uid_text = after_uid[0..third]
        if uid_text.len == 0:
            return
        let uid = parse.parse_int(uid_text)
        this.users.push(UserEntry(
            uid = uid,
            name = string.String.from_str(line[0..first]),
        ))

    public function user_for_uid(uid: int) -> string.String:
        var index: ptr_uint = 0
        while index < this.users.len():
            match this.users.at(index):
                Option.some as payload:
                    if payload.value.uid == uid:
                        return string.String.from_str(payload.value.name.as_str())
                Option.none:
                    pass
            index += 1
        return string.String.from_str(f"#{uid}")

    public function find(pid: int) -> Option[Process]:
        let index = this.index_of(pid)
        if index < 0:
            return Option[Process].none
        return this.processes.at(ptr_uint<-index)

    public editable function toggle_collapsed(pid: int) -> void:
        let index = this.index_of(pid)
        if index < 0:
            return
        let pointer = this.processes.get(ptr_uint<-index) else:
            return
        unsafe:
            read(pointer).collapsed = not read(pointer).collapsed

    public editable function set_all_collapsed(value: bool) -> void:
        var index: ptr_uint = 0
        while index < this.processes.len():
            let pointer = this.processes.get(index) else:
                index += 1
                continue
            unsafe:
                read(pointer).collapsed = value
            index += 1

## Global sort selection.  `Vec.sort_by` takes a plain `proc`, so the key and
## direction live here and are set immediately before the sort (single-threaded).
var active_sort: ProcSort = ProcSort.cpu
var active_reverse: bool = true


public function sort_processes(
    processes: ref[vec.Vec[Process]],
    key: ProcSort,
    reverse: bool,
) -> void:
    active_sort = key
    active_reverse = reverse
    processes.sort_by(compare_process)


function compare_process(left: ptr[Process], right: ptr[Process]) -> int:
    let a = unsafe: read(left)
    let b = unsafe: read(right)
    var result: int = 0
    match active_sort:
        ProcSort.cpu:
            result = compare_float(a.cpu_percent, b.cpu_percent)
        ProcSort.memory:
            result = compare_ulong(a.rss_bytes, b.rss_bytes)
        ProcSort.pid:
            result = compare_int(a.pid, b.pid)
        ProcSort.name:
            result = compare_text(a.name.as_str(), b.name.as_str())
        ProcSort.user:
            result = compare_text(a.user.as_str(), b.user.as_str())
        ProcSort.threads:
            result = compare_int(a.threads, b.threads)
        ProcSort.state:
            result = compare_int(int<-a.state, int<-b.state)
    if result == 0:
        result = compare_int(a.pid, b.pid)
    if active_reverse:
        return -result
    return result


function compare_int(left: int, right: int) -> int:
    if left < right:
        return -1
    if left > right:
        return 1
    return 0


function compare_ulong(left: ulong, right: ulong) -> int:
    if left < right:
        return -1
    if left > right:
        return 1
    return 0


function compare_float(left: float, right: float) -> int:
    if left < right:
        return -1
    if left > right:
        return 1
    return 0


## Case-insensitive byte compare; enough for command and user names.
function compare_text(left: str, right: str) -> int:
    var index: ptr_uint = 0
    while index < left.len and index < right.len:
        let a = lower_byte(left.byte_at(index))
        let b = lower_byte(right.byte_at(index))
        if a < b:
            return -1
        if a > b:
            return 1
        index += 1
    if left.len < right.len:
        return -1
    if left.len > right.len:
        return 1
    return 0


function lower_byte(value: ubyte) -> ubyte:
    if value >= 65 and value <= 90:
        return value + 32
    return value


function is_digit(value: ubyte) -> bool:
    return value >= 48 and value <= 57


## `true` when `needle` occurs in `haystack`, ignoring ASCII case.
public function contains_text(haystack: str, needle: str) -> bool:
    if needle.len == 0:
        return true
    if needle.len > haystack.len:
        return false
    var index: ptr_uint = 0
    while index + needle.len <= haystack.len:
        var matched = true
        var offset: ptr_uint = 0
        while offset < needle.len:
            if lower_byte(haystack.byte_at(index + offset)) != lower_byte(
                needle.byte_at(offset)
            ):
                matched = false
                break
            offset += 1
        if matched:
            return true
        index += 1
    return false


public function matches_filter(process: Process, filter: str) -> bool:
    if filter.len == 0:
        return true
    if contains_text(process.name.as_str(), filter):
        return true
    if contains_text(process.cmd.as_str(), filter):
        return true
    if contains_text(process.user.as_str(), filter):
        return true
    var pid_buffer: str_buffer[16]
    pid_buffer.assign_format(f"#{process.pid}")
    return contains_text(pid_buffer.as_str(), filter)


## Flat or tree rows into `processes`.  With a filter, parents are not
## synthesized: the user asked for matches, not a forest.
public function build_rows(
    processes: ref[vec.Vec[Process]],
    tree: bool,
    filter: str,
) -> vec.Vec[ProcRow]:
    var rows = vec.Vec[ProcRow].create()
    if filter.len > 0 or not tree:
        var index: ptr_uint = 0
        while index < processes.len():
            match processes.at(index):
                Option.some as payload:
                    if filter.len == 0 or matches_filter(payload.value, filter):
                        rows.push(ProcRow(
                            pid = payload.value.pid,
                            depth = 0,
                            has_children = false,
                        ))
                Option.none:
                    pass
            index += 1
        return rows

    var visited = vec.Vec[int].create()
    defer: visited.release()
    var roots = vec.Vec[int].create()
    defer: roots.release()
    var index: ptr_uint = 0
    while index < processes.len():
        match processes.at(index):
            Option.some as payload:
                let process = payload.value
                if process.ppid <= 0 or parent_missing(processes, process.ppid):
                    roots.push(process.pid)
            Option.none:
                pass
        index += 1

    var root_index: ptr_uint = 0
    while root_index < roots.len():
        match roots.at(root_index):
            Option.some as payload:
                append_tree(
                    processes,
                    ref_of(rows),
                    ref_of(visited),
                    payload.value,
                    0,
                )
            Option.none:
                pass
        root_index += 1
    return rows


function parent_missing(processes: ref[vec.Vec[Process]], ppid: int) -> bool:
    var index: ptr_uint = 0
    while index < processes.len():
        match processes.at(index):
            Option.some as payload:
                if payload.value.pid == ppid:
                    return false
            Option.none:
                pass
        index += 1
    return true


function append_tree(
    processes: ref[vec.Vec[Process]],
    rows: ref[vec.Vec[ProcRow]],
    visited: ref[vec.Vec[int]],
    pid: int,
    depth: int,
) -> void:
    if contains_int(visited, pid):
        return
    visited.push(pid)
    var process_index: ptr_uint = 0
    var found = false
    var collapsed = false
    while process_index < processes.len():
        match processes.at(process_index):
            Option.some as payload:
                if payload.value.pid == pid:
                    found = true
                    collapsed = payload.value.collapsed
                    break
            Option.none:
                pass
        process_index += 1
    if not found:
        return
    let has_children = any_child(processes, pid)
    rows.push(ProcRow(pid = pid, depth = depth, has_children = has_children))
    if collapsed or not has_children:
        return

    var child_index: ptr_uint = 0
    while child_index < processes.len():
        match processes.at(child_index):
            Option.some as payload:
                if payload.value.ppid == pid:
                    append_tree(
                        processes,
                        rows,
                        visited,
                        payload.value.pid,
                        depth + 1,
                    )
            Option.none:
                pass
        child_index += 1


function any_child(processes: ref[vec.Vec[Process]], pid: int) -> bool:
    var index: ptr_uint = 0
    while index < processes.len():
        match processes.at(index):
            Option.some as payload:
                if payload.value.ppid == pid:
                    return true
            Option.none:
                pass
        index += 1
    return false


function contains_int(values: ref[vec.Vec[int]], value: int) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        match values.at(index):
            Option.some as item:
                if item.value == value:
                    return true
            Option.none:
                pass
        index += 1
    return false


## Read the inspector's extra files for one process.  The returned Strings are
## owned; call `release` after drawing.
public function read_details(
    process: Process,
    uptime_seconds: ulong,
    clock_ticks: ulong,
) -> ProcDetails:
    var details = ProcDetails.empty()
    details.valid = true
    details.pid = process.pid
    details.ppid = process.ppid
    details.uid = process.uid
    details.user = string.String.from_str(process.user.as_str())
    details.name = string.String.from_str(process.name.as_str())
    details.cmd = string.String.from_str(process.cmd.as_str())
    details.state = process.state
    details.nice = process.nice
    details.threads = process.threads
    details.cpu_percent = process.cpu_percent
    details.vm_rss = process.rss_bytes
    if clock_ticks > 0:
        let started = process.start_ticks / clock_ticks
        details.started_seconds_ago = if uptime_seconds >= started: uptime_seconds - started else: 0

    var path_buffer: str_buffer[64]
    path_buffer.assign_format(f"/proc/#{process.pid}/status")
    match io.read_text(path_buffer.as_str()):
        Option.some as payload:
            var page = payload.value
            defer: page.release()
            var lines = parse.Lines.create(page.as_str())
            while true:
                match lines.next():
                    Option.none:
                        break
                    Option.some as line:
                        let value = line.value
                        if value.starts_with("VmRSS:"):
                            details.vm_rss = parse.key_value(value, "VmRSS:") * 1024
                        else if value.starts_with("VmSize:"):
                            details.vm_size = parse.key_value(value, "VmSize:") * 1024
                        else if value.starts_with("Uid:"):
                            details.uid = parse.parse_int(value[4..value.len])
        Option.none:
            pass

    path_buffer.assign_format(f"/proc/#{process.pid}/io")
    match io.read_text(path_buffer.as_str()):
        Option.some as payload:
            var page = payload.value
            defer: page.release()
            var lines = parse.Lines.create(page.as_str())
            while true:
                match lines.next():
                    Option.none:
                        break
                    Option.some as line:
                        let value = line.value
                        if value.starts_with("read_bytes:"):
                            details.io_read = parse.key_value(value, "read_bytes:")
                        else if value.starts_with("write_bytes:"):
                            details.io_write = parse.key_value(value, "write_bytes:")
        Option.none:
            pass

    path_buffer.assign_format(f"/proc/#{process.pid}/exe")
    match fs.canonicalize(path_buffer.as_str()):
        Result.success as payload:
            details.exe = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()

    return details


function load_identity(
    process: ref[Process],
    users: ref[vec.Vec[UserEntry]],
    page_size: ulong,
) -> bool:
    var path_buffer: str_buffer[64]

    path_buffer.assign_format(f"/proc/#{process.pid}/comm")
    var name_raw = zero[array[char, 256]]
    let name_len = sys.read_file(
        path_buffer.as_str(), ptr_of(name_raw[0]), name_raw.as_span().len
    )
    if name_len > 0:
        let name_text = unsafe: str(data = ptr_of(name_raw[0]), len = name_len)
        process.name = string.String.from_str(name_text.trim_ascii_whitespace())
    else:
        process.name.assign(f"#{process.pid}")

    path_buffer.assign_format(f"/proc/#{process.pid}/cmdline")
    var cmd_raw = zero[array[char, 4096]]
    let cmd_len = sys.read_file(
        path_buffer.as_str(), ptr_of(cmd_raw[0]), cmd_raw.as_span().len
    )
    if cmd_len > 0:
        let cmd_text = unsafe: str(data = ptr_of(cmd_raw[0]), len = cmd_len)
        process.cmd = sanitize_cmdline(cmd_text, process.name.as_str())
    else:
        process.cmd = string.String.from_str(process.name.as_str())

    path_buffer.assign_format(f"/proc/#{process.pid}/status")
    var status_raw = zero[array[char, 4096]]
    let status_len = sys.read_file(
        path_buffer.as_str(),
        ptr_of(status_raw[0]),
        status_raw.as_span().len,
    )
    if status_len > 0:
        let status_text = unsafe: str(data = ptr_of(status_raw[0]), len = status_len)
        var lines = parse.Lines.create(status_text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as line:
                    if line.value.starts_with("Uid:"):
                        process.uid = parse.parse_int(line.value[4..line.value.len])
                        break
    process.user = user_for(users, process.uid)

    path_buffer.assign_format(f"/proc/#{process.pid}/stat")
    var stat_raw = zero[array[char, 1024]]
    let stat_len = sys.read_file(
        path_buffer.as_str(), ptr_of(stat_raw[0]), stat_raw.as_span().len
    )
    if stat_len == 0:
        return false
    let stat_text = unsafe: str(data = ptr_of(stat_raw[0]), len = stat_len)
    match parse_proc_stat(stat_text):
        Option.none:
            return false
        Option.some as parsed:
            let stat = parsed.value
            process.ppid = stat.ppid
            process.state = stat.state
            process.nice = stat.nice
            process.threads = stat.threads
            process.start_ticks = stat.start_ticks
            process.rss_bytes = stat.rss_pages * page_size
            process.cpu_ticks = stat.cpu_ticks
            process.previous_cpu_ticks = stat.cpu_ticks
            process.seen = true
    return true


function sanitize_cmdline(page: str, fallback: str) -> string.String:
    var result = string.String.with_capacity(page.len)
    var index: ptr_uint = 0
    while index < page.len and index < 1024:
        let value_byte = page.byte_at(index)
        if value_byte == 0 or value_byte == 10 or value_byte == 13 or value_byte == 9:
            result.push_byte(32)
        else if value_byte < 32:
            result.push_byte(32)
        else:
            result.push_byte(value_byte)
        index += 1
    while result.len() > 0:
        let last = result.as_str().byte_at(result.len() - 1)
        if last == 32 or last == 9 or last == 10:
            result.truncate(result.len() - 1)
        else:
            break
    if result.len() == 0:
        result.assign(fallback)
    return result


function user_for(users: ref[vec.Vec[UserEntry]], uid: int) -> string.String:
    var index: ptr_uint = 0
    while index < users.len():
        match users.at(index):
            Option.some as payload:
                if payload.value.uid == uid:
                    return string.String.from_str(payload.value.name.as_str())
            Option.none:
                pass
        index += 1
    return string.String.from_str(f"#{uid}")


function release_process(process: ref[Process]) -> void:
    process.name.release()
    process.cmd.release()
    process.user.release()

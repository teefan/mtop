## Process sorting, filtering, tree flattening, and signal-safe metadata.

import data.proc as procs
import std.string as string
import std.vec as vec


function make_process(pid: int, ppid: int, cpu: float, memory: ulong) -> procs.Process:
    return procs.Process(
        pid = pid,
        ppid = ppid,
        name = string.String.from_str(f"proc##{pid}"),
        cmd = string.String.from_str(f"/bin/proc##{pid} --flag"),
        user = string.String.from_str("teefan"),
        uid = 1000,
        state = 'S',
        nice = 0,
        threads = 1,
        cpu_ticks = 0,
        previous_cpu_ticks = 0,
        start_ticks = 0,
        rss_bytes = memory,
        cpu_percent = cpu,
        seen = true,
        collapsed = false,
    )


function release_all(values: ref[vec.Vec[procs.Process]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        match values.at(index):
            Option.some as payload:
                var process = payload.value
                process.name.release()
                process.cmd.release()
                process.user.release()
            Option.none:
                pass
        index += 1
    values.release()


@[test]
function test_sort_cpu() -> void:
    var values = vec.Vec[procs.Process].create()
    values.push(make_process(1, 0, 3.0, 100))
    values.push(make_process(2, 0, 42.0, 200))
    values.push(make_process(3, 0, 12.0, 300))
    procs.sort_processes(ref_of(values), procs.ProcSort.cpu, true)
    expect_eq(values.at(0).unwrap().pid, 2)
    expect_eq(values.at(1).unwrap().pid, 3)
    expect_eq(values.at(2).unwrap().pid, 1)
    release_all(ref_of(values))


@[test]
function test_sort_memory_and_name() -> void:
    var values = vec.Vec[procs.Process].create()
    values.push(make_process(10, 0, 0.0, 300))
    values.push(make_process(20, 0, 0.0, 100))
    procs.sort_processes(ref_of(values), procs.ProcSort.memory, true)
    expect_eq(values.at(0).unwrap().pid, 10)
    procs.sort_processes(ref_of(values), procs.ProcSort.name, false)
    expect_eq(values.at(0).unwrap().pid, 10)
    release_all(ref_of(values))


@[test]
function test_filter() -> void:
    let process = make_process(4242, 1, 1.5, 100)
    defer:
        var copy = process
        copy.name.release()
        copy.cmd.release()
        copy.user.release()
    expect(procs.matches_filter(process, "proc#42"))
    expect(procs.matches_filter(process, "TEEFAN"))
    expect(procs.matches_filter(process, "4242"))
    expect(not procs.matches_filter(process, "firefox"))


@[test]
function test_tree_rows() -> void:
    var values = vec.Vec[procs.Process].create()
    values.push(make_process(1, 0, 10.0, 10))
    values.push(make_process(2, 1, 5.0, 10))
    values.push(make_process(3, 2, 1.0, 10))
    values.push(make_process(4, 0, 2.0, 10))
    procs.sort_processes(ref_of(values), procs.ProcSort.cpu, true)
    var rows = procs.build_rows(ref_of(values), true, "")
    defer: rows.release()
    expect(rows.len() >= 4)
    var root_found = false
    var child_depth = -1
    var grandchild_depth = -1
    var index: ptr_uint = 0
    while index < rows.len():
        let row = rows.at(index).unwrap()
        if row.pid == 1:
            root_found = true
        if row.pid == 2:
            child_depth = row.depth
        if row.pid == 3:
            grandchild_depth = row.depth
        index += 1
    expect(root_found)
    expect_eq(child_depth, 1)
    expect_eq(grandchild_depth, 2)
    release_all(ref_of(values))


@[test]
function test_flat_filter_rows() -> void:
    var values = vec.Vec[procs.Process].create()
    values.push(make_process(1, 0, 10.0, 10))
    values.push(make_process(2, 0, 5.0, 10))
    procs.sort_processes(ref_of(values), procs.ProcSort.cpu, true)
    var rows = procs.build_rows(ref_of(values), true, "proc#2")
    defer: rows.release()
    expect_eq(rows.len(), 1)
    expect_eq(rows.at(0).unwrap().pid, 2)
    expect_eq(rows.at(0).unwrap().depth, 0)
    release_all(ref_of(values))

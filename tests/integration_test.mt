## Real `/proc` integration: one full sample, then a steady-state sample.

import data.sample as sample
import std.time as time


@[test]
function test_real_sample() -> void:
    var snapshot = sample.Snapshot.create()
    defer: snapshot.release()

    let first_start = time.now()
    snapshot.refresh(1.0, true)
    let first_elapsed = time.now() - first_start
    expect(snapshot.system.hostname.len() > 0)
    expect(snapshot.system.kernel.len() > 0)
    expect(snapshot.system.cpu_model.len() > 0)
    expect(snapshot.cpu.core_count >= 1)
    expect(snapshot.memory.total > 0)
    expect(snapshot.memory.used <= snapshot.memory.total)
    expect(snapshot.network.interfaces.len() >= 1)
    expect(snapshot.disks.mounts.len() >= 1)
    expect(snapshot.processes.processes.len() > 0)
    expect(snapshot.cpu.total_history.len() == 1)
    expect(first_elapsed >= 0)

    snapshot.refresh(1.0, true)
    expect(snapshot.cpu.total_history.len() == 2)
    expect(snapshot.memory.used_history.len() == 2)
    expect(snapshot.cpu.total_percent >= 0.0)
    expect(snapshot.cpu.total_percent <= 100.0)
    var index: int = 0
    while index < snapshot.cpu.core_count and index < 256:
        expect(snapshot.cpu.cores[index] >= 0.0)
        expect(snapshot.cpu.cores[index] <= 100.0)
        index += 1

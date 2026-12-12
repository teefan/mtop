## One coherent sample of the whole machine.

import data.battery as battery
import data.cpu as cpu
import data.disk as disk
import data.gpu as gpu
import data.mem as mem
import data.net as net
import data.proc as procs
import data.system as system
import sys

public struct Snapshot:
    system: system.SystemInfo
    cpu: cpu.CpuState
    memory: mem.MemState
    network: net.NetState
    disks: disk.DiskState
    processes: procs.ProcState
    gpu: gpu.GpuState
    battery: battery.BatteryState
    sample_ms: double
    interval_seconds: double


extending Snapshot:
    public static function create() -> Snapshot:
        return Snapshot(
            system = system.SystemInfo.empty(),
            cpu = cpu.CpuState.create(),
            memory = mem.MemState.create(),
            network = net.NetState.create(),
            disks = disk.DiskState.create(),
            processes = procs.ProcState.create(),
            gpu = gpu.GpuState.create(),
            battery = battery.BatteryState.create(),
            sample_ms = 0.0,
            interval_seconds = 1.0,
        )

    public editable function release() -> void:
        this.system.release()
        this.cpu.release()
        this.memory.used_history.clear()
        this.network.release()
        this.disks.release()
        this.processes.release()
        this.gpu.release()
        this.battery.release()

    ## The first call performs the full identity work; later calls are steady
    ## state.  `interval` is the wall time since the previous sample and is used
    ## by the net and disk rate deltas.
    public editable function refresh(interval: double, update_processes: bool) -> void:
        this.interval_seconds = interval
        this.system.refresh(sys.page_size())
        this.cpu.refresh()
        this.memory.refresh()
        this.network.refresh(interval)
        this.disks.refresh(interval)
        let ignored = if this.gpu.streaming: this.gpu.stream.pid else: 0
        if update_processes:
            this.processes.refresh(
                this.cpu.last_total_ticks,
                this.cpu.core_count,
                this.system.page_size,
                ignored,
            )
        this.gpu.refresh()
        this.battery.refresh()

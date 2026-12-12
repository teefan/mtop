## Memory and swap from `/proc/meminfo`.

import data.dimm as dimm
import data.io as io
import data.parse as parse
import history

public struct MemState:
    total: ulong
    free: ulong
    available: ulong
    cached: ulong
    buffers: ulong
    used: ulong
    swap_total: ulong
    swap_free: ulong
    swap_used: ulong

    used_percent: float
    available_percent: float
    cached_percent: float
    free_percent: float
    swap_percent: float

    used_history: history.History
    inventory: dimm.Inventory


extending MemState:
    public static function create() -> MemState:
        return MemState(
            total = 0,
            free = 0,
            available = 0,
            cached = 0,
            buffers = 0,
            used = 0,
            swap_total = 0,
            swap_free = 0,
            swap_used = 0,
            used_percent = 0.0,
            available_percent = 0.0,
            cached_percent = 0.0,
            free_percent = 0.0,
            swap_percent = 0.0,
            used_history = history.History.create(),
            inventory = dimm.Inventory.create(),
        )

    public editable function release() -> void:
        this.used_history.clear()
        this.inventory.release()

    public editable function refresh() -> void:
        this.inventory.ensure()
        match io.read_text("/proc/meminfo"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str())

    public editable function consume(text: str) -> void:
        var lines = parse.Lines.create(text)
        var total: ulong = 0
        var free: ulong = 0
        var available: ulong = 0
        var cached: ulong = 0
        var reclaimable: ulong = 0
        var buffers: ulong = 0
        var swap_total: ulong = 0
        var swap_free: ulong = 0
        var has_available = false

        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    if line.starts_with("MemTotal:"):
                        total = parse.key_value(line, "MemTotal:") * 1024
                    else if line.starts_with("MemFree:"):
                        free = parse.key_value(line, "MemFree:") * 1024
                    else if line.starts_with("MemAvailable:"):
                        available = parse.key_value(line, "MemAvailable:") * 1024
                        has_available = true
                    else if line.starts_with("Cached:"):
                        cached = parse.key_value(line, "Cached:") * 1024
                    else if line.starts_with("SReclaimable:"):
                        reclaimable = parse.key_value(line, "SReclaimable:") * 1024
                    else if line.starts_with("Buffers:"):
                        buffers = parse.key_value(line, "Buffers:") * 1024
                    else if line.starts_with("SwapTotal:"):
                        swap_total = parse.key_value(line, "SwapTotal:") * 1024
                    else if line.starts_with("SwapFree:"):
                        swap_free = parse.key_value(line, "SwapFree:") * 1024

        this.total = total
        this.free = free
        this.buffers = buffers
        this.cached = cached + reclaimable
        if has_available:
            this.available = available
        else:
            this.available = free + this.cached
        if this.available > total:
            this.available = total
        this.used = total - this.available
        this.swap_total = swap_total
        this.swap_free = swap_free
        if swap_total > 0 and swap_free <= swap_total:
            this.swap_used = swap_total - swap_free
        else:
            this.swap_used = 0

        if total > 0:
            this.used_percent = percent(this.used, total)
            this.available_percent = percent(this.available, total)
            this.cached_percent = percent(this.cached, total)
            this.free_percent = percent(this.free, total)
        else:
            this.used_percent = 0.0
            this.available_percent = 0.0
            this.cached_percent = 0.0
            this.free_percent = 0.0
        if swap_total > 0:
            this.swap_percent = percent(this.swap_used, swap_total)
        else:
            this.swap_percent = 0.0

        ## A DMI record can name slots but omit the populated modules.  An
        ## "all empty" inventory with installed RAM is a bad record, not an
        ## empty machine; fall back to the four-slot schematic.
        if this.total > 0 and this.inventory.known:
            if this.inventory.populated_count() == 0:
                this.inventory.known = false

        this.used_history.push(this.used_percent)


function percent(value: ulong, total: ulong) -> float:
    if total == 0:
        return 0.0
    return (value * 100.0 / total)

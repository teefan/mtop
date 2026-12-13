## Memory and swap from `/proc/meminfo`.

import data.dimm as dimm
import data.io as io
import data.parse as parse
import history
import sys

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
    dirty: ulong
    writeback: ulong

    swap_in_rate: double
    swap_out_rate: double
    page_in_rate: double
    page_out_rate: double
    reclaim_rate: double
    previous_pswpin: ulong
    previous_pswpout: ulong
    previous_pgpgin: ulong
    previous_pgpgout: ulong
    previous_reclaim: ulong
    activity_ready: bool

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
            dirty = 0,
            writeback = 0,
            swap_in_rate = 0.0,
            swap_out_rate = 0.0,
            page_in_rate = 0.0,
            page_out_rate = 0.0,
            reclaim_rate = 0.0,
            previous_pswpin = 0,
            previous_pswpout = 0,
            previous_pgpgin = 0,
            previous_pgpgout = 0,
            previous_reclaim = 0,
            activity_ready = false,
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

    public editable function refresh(dt: double) -> void:
        let elapsed = if dt > 0.01: dt else: 1.0
        this.inventory.ensure()
        match io.read_text("/proc/meminfo"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str())
        match io.read_text("/proc/vmstat"):
            Option.none:
                this.clear_rates()
            Option.some as payload:
                var vm_page = payload.value
                defer: vm_page.release()
                this.consume_activity(vm_page.as_str(), elapsed)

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
        var dirty: ulong = 0
        var writeback: ulong = 0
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
                    else if line.starts_with("Dirty:"):
                        dirty = parse.key_value(line, "Dirty:") * 1024
                    else if line.starts_with("Writeback:"):
                        writeback = parse.key_value(line, "Writeback:") * 1024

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
        this.dirty = dirty
        this.writeback = writeback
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

    public editable function consume_activity(
        text: str,
        elapsed: double,
    ) -> void:
        var pswpin: ulong = 0
        var pswpout: ulong = 0
        var pgpgin: ulong = 0
        var pgpgout: ulong = 0
        var reclaim: ulong = 0
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    if line.starts_with("pswpin "):
                        pswpin = parse.number_after(line, 0)
                    else if line.starts_with("pswpout "):
                        pswpout = parse.number_after(line, 0)
                    else if line.starts_with("pgpgin "):
                        pgpgin = parse.number_after(line, 0)
                    else if line.starts_with("pgpgout "):
                        pgpgout = parse.number_after(line, 0)
                    else if line.starts_with("pgscan_direct "):
                        reclaim += parse.number_after(line, 0)
                    else if line.starts_with("pgscan_kswapd "):
                        reclaim += parse.number_after(line, 0)

        if this.activity_ready:
            let page_bytes = double<-sys.page_size()
            this.swap_in_rate = (
                double<-counter_delta(pswpin, this.previous_pswpin)
                * page_bytes / elapsed
            )
            this.swap_out_rate = (
                double<-counter_delta(pswpout, this.previous_pswpout)
                * page_bytes / elapsed
            )
            this.page_in_rate = (
                double<-counter_delta(pgpgin, this.previous_pgpgin)
                / elapsed
            )
            this.page_out_rate = (
                double<-counter_delta(pgpgout, this.previous_pgpgout)
                / elapsed
            )
            this.reclaim_rate = (
                double<-counter_delta(reclaim, this.previous_reclaim)
                / elapsed
            )
        else:
            this.activity_ready = true
            this.swap_in_rate = 0.0
            this.swap_out_rate = 0.0
            this.page_in_rate = 0.0
            this.page_out_rate = 0.0
            this.reclaim_rate = 0.0
        this.previous_pswpin = pswpin
        this.previous_pswpout = pswpout
        this.previous_pgpgin = pgpgin
        this.previous_pgpgout = pgpgout
        this.previous_reclaim = reclaim

    editable function clear_rates() -> void:
        this.swap_in_rate = 0.0
        this.swap_out_rate = 0.0
        this.page_in_rate = 0.0
        this.page_out_rate = 0.0
        this.reclaim_rate = 0.0


function percent(value: ulong, total: ulong) -> float:
    if total == 0:
        return 0.0
    return (value * 100.0 / total)


function counter_delta(current: ulong, previous: ulong) -> ulong:
    if current < previous:
        return 0
    return current - previous

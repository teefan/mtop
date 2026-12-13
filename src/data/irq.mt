## Device interrupt deltas from `/proc/interrupts`.
##
## Only device lines are classified and summed.  Timer, IPI, and other
## scheduler noise is ignored, so a per-core spark means device work.

import data.io as io
import data.parse as parse

public const MAX_IRQ_CORES: int = 256

public enum IrqKind: int
    audio = 0
    wifi = 1
    gpu = 2
    nvme = 3
    net = 4
    usb = 5

public const IRQ_KINDS: int = 6

public struct IrqState:
    ready: bool
    core_count: int
    per_core: array[ulong, MAX_IRQ_CORES]
    per_core_delta: array[ulong, MAX_IRQ_CORES]
    totals: array[ulong, IRQ_KINDS]
    delta: array[ulong, IRQ_KINDS]
    has_history: bool


extending IrqState:
    public static function create() -> IrqState:
        return IrqState(
            ready = false,
            core_count = 0,
            per_core = zero[array[ulong, MAX_IRQ_CORES]],
            per_core_delta = zero[array[ulong, MAX_IRQ_CORES]],
            totals = zero[array[ulong, IRQ_KINDS]],
            delta = zero[array[ulong, IRQ_KINDS]],
            has_history = false,
        )

    public editable function release() -> void:
        this.ready = false
        this.has_history = false

    public editable function refresh() -> void:
        match io.read_text("/proc/interrupts"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str())

    public editable function consume(text: str) -> void:
        var cores = zero[array[ulong, MAX_IRQ_CORES]]
        var totals = zero[array[ulong, IRQ_KINDS]]
        var core_count = this.core_count
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    let kind = classify(line)
                    if kind < 0:
                        continue
                    let match_colon = parse.find(line, ":")
                    match match_colon:
                        Option.none:
                            continue
                        Option.some as colon:
                            var words = parse.Words.create(
                                line[colon.value + 1..line.len]
                            )
                            var field: int = 0
                            var line_total: ulong = 0
                            while field < MAX_IRQ_CORES:
                                match words.next():
                                    Option.none:
                                        break
                                    Option.some as token:
                                        if (
                                            token.value.len == 0
                                            or not is_digit(
                                                token.value.byte_at(0)
                                            )
                                        ):
                                            break
                                        let count = parse.parse_ulong(
                                            token.value
                                        )
                                        cores[field] += count
                                        line_total += count
                                        if field + 1 > core_count:
                                            core_count = field + 1
                                        field += 1
                            totals[kind] += line_total

        this.core_count = core_count
        if this.has_history:
            var index: int = 0
            while index < core_count:
                this.per_core_delta[index] = counter_delta(
                    cores[index], this.per_core[index]
                )
                index += 1
            var kind_index: int = 0
            while kind_index < IRQ_KINDS:
                this.delta[kind_index] = counter_delta(
                    totals[kind_index], this.totals[kind_index]
                )
                kind_index += 1
        else:
            this.has_history = true
            var index: int = 0
            while index < MAX_IRQ_CORES:
                this.per_core_delta[index] = 0
                index += 1
            var kind_index: int = 0
            while kind_index < IRQ_KINDS:
                this.delta[kind_index] = 0
                kind_index += 1
        this.per_core = cores
        this.totals = totals
        this.ready = true

    public function delta_for(kind: IrqKind) -> ulong:
        return this.delta[int<-kind]

    public function core_delta(index: int) -> ulong:
        if index < 0 or index >= this.core_count:
            return 0
        return this.per_core_delta[index]


## -1 means "not a device line we track".
function classify(line: str) -> int:
    if parse.find(line, "snd_hda_intel").is_some():
        return int<-IrqKind.audio
    if parse.find(line, "iwlwifi").is_some():
        return int<-IrqKind.wifi
    if parse.find(line, "nvidia").is_some():
        return int<-IrqKind.gpu
    if parse.find(line, "nvme").is_some():
        return int<-IrqKind.nvme
    if parse.find(line, "xhci_hcd").is_some():
        return int<-IrqKind.usb
    if (
        parse.find(line, "eno1").is_some()
        or parse.find(line, "enp").is_some()
        or parse.find(line, "eth").is_some()
    ):
        return int<-IrqKind.net
    return -1


function is_digit(value: ubyte) -> bool:
    return value >= 48 and value <= 57


function counter_delta(current: ulong, previous: ulong) -> ulong:
    if current < previous:
        return 0
    return current - previous

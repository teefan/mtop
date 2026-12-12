## Optional GPU card.
##
## NVIDIA is queried through `nvidia-smi` every ten samples (a query costs tens
## of milliseconds, so it must not run at the sample rate).  AMD exposes live
## utilization and VRAM through sysfs and is read every sample.  A machine with
## neither simply has no GPU card.

import data.io as io
import data.parse as parse
import history
import std.process as process
import std.string as string

public enum GpuVendor: int
    none = 0
    nvidia = 1
    amd = 2

public struct GpuState:
    vendor: GpuVendor
    name: string.String
    card: string.String
    utilization: float
    mem_used: ulong
    mem_total: ulong
    temp_c: float
    power_w: float
    valid: bool
    detected: bool
    countdown: int
    utilization_history: history.History
    sample_count: ptr_uint
    streaming: bool
    stream: process.ChildProcess
    stream_buffer: string.String


extending GpuState:
    public static function create() -> GpuState:
        return GpuState(
            vendor = GpuVendor.none,
            name = string.String.create(),
            card = string.String.create(),
            utilization = 0.0,
            mem_used = 0,
            mem_total = 0,
            temp_c = -1000.0,
            power_w = 0.0,
            valid = false,
            detected = false,
            countdown = 0,
            utilization_history = history.History.create(),
            sample_count = 0,
            streaming = false,
            stream = zero[process.ChildProcess],
            stream_buffer = string.String.create(),
        )

    public editable function release() -> void:
        if this.streaming:
            var child = this.stream
            let _ = child.kill(9)
            let _ = child.wait()
            this.streaming = false
        this.stream_buffer.release()
        this.name.release()
        this.card.release()

    public editable function refresh() -> void:
        if not this.detected:
            this.detect()
        if this.vendor == GpuVendor.none:
            return
        if this.vendor == GpuVendor.amd:
            this.read_amd()
        else if this.streaming:
            this.consume_stream()
        else if this.countdown <= 0:
            if not query_nvidia_once(ref_of(this)):
                this.vendor = GpuVendor.none
                return
            this.countdown = 10
        this.countdown -= 1
        this.utilization_history.push(this.utilization)
        this.sample_count += 1

    editable function detect() -> void:
        this.detected = true
        ## NVIDIA first: a hybrid laptop can also expose a tiny AMD iGPU, and
        ## the discrete card is the one the user wants on the card.
        if start_nvidia_stream(ref_of(this)):
            this.vendor = GpuVendor.nvidia
            return
        if query_nvidia_once(ref_of(this)) and this.valid:
            this.vendor = GpuVendor.nvidia
            return
        if detect_amd(ref_of(this)):
            this.vendor = GpuVendor.amd
            return
        this.vendor = GpuVendor.none

    editable function read_amd() -> void:
        if this.card.len() > 0:
            read_amd_from(ref_of(this), this.card.as_str())

    editable function consume_stream() -> void:
        match this.stream.read_stdout(0):
            Result.failure as failure:
                var error = failure.error
                error.release()
                this.streaming = false
                if not this.valid:
                    this.vendor = GpuVendor.none
            Result.success as payload:
                var result = payload.value
                if result.closed:
                    this.streaming = false
                    if not this.valid:
                        this.vendor = GpuVendor.none
                if result.data.len() > 0:
                    this.stream_buffer.append(result.data.as_str())
                    this.consume_stream_lines()
                result.data.release()

    editable function consume_stream_lines() -> void:
        let text = this.stream_buffer.as_str()
        if text.len > 8192:
            this.stream_buffer.clear()
            return
        var last_newline: ptr_uint = 0
        var found = false
        var index: ptr_uint = 0
        while index < text.len:
            if text.byte_at(index) == 10:
                last_newline = index
                found = true
            index += 1
        if not found:
            return
        var lines = parse.Lines.create(text[0..last_newline])
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as line:
                    let _ = parse_nvidia_line(ref_of(this), line.value)
        let tail = text[last_newline + 1..text.len]
        var next = string.String.create()  # lint: ignore
        next.append(tail)
        this.stream_buffer.release()
        this.stream_buffer = next


function detect_amd(state: ref[GpuState]) -> bool:
    match io.list_names("/sys/class/drm"):
        Option.none:
            return false
        Option.some as payload:
            var names = payload.value
            defer: io.release_names(ref_of(names))
            var index: ptr_uint = 0
            while index < names.len():
                match names.at(index):
                    Option.some as entry:
                        let name = entry.value.as_str()
                        if name.starts_with("card") and not name.starts_with("card0-"):
                            var base = string.String.create()
                            defer: base.release()
                            base.assign("/sys/class/drm/")
                            base.append(name)
                            base.append("/device/gpu_busy_percent")
                            if io.file_exists(base.as_str()):
                                state.card.assign(name)
                                read_amd_from(state, name)
                                return state.valid
                    Option.none:
                        pass
                index += 1
    return false


function read_amd_from(state: ref[GpuState], card: str) -> void:
    var base = string.String.create()
    defer: base.release()
    base.assign("/sys/class/drm/")
    base.append(card)
    base.append("/device/")
    var busy_path = string.String.create()
    defer: busy_path.release()
    busy_path.assign(base.as_str())
    busy_path.append("gpu_busy_percent")
    match io.read_first_line(busy_path.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            state.utilization = float<-parse.parse_double(text.as_str())
        Option.none:
            return
    var used_path = string.String.create()
    defer: used_path.release()
    used_path.assign(base.as_str())
    used_path.append("mem_info_vram_used")
    match io.read_first_line(used_path.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            state.mem_used = parse.parse_ulong(text.as_str())
        Option.none:
            pass
    var total_path = string.String.create()
    defer: total_path.release()
    total_path.assign(base.as_str())
    total_path.append("mem_info_vram_total")
    match io.read_first_line(total_path.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            state.mem_total = parse.parse_ulong(text.as_str())
        Option.none:
            pass
    if state.name.len() == 0:
        state.name.assign("AMD GPU")
    state.temp_c = read_hwmon_temperature(base.as_str())
    state.valid = true


function read_hwmon_temperature(device_base: str) -> float:
    var hwmon_base = string.String.create()
    defer: hwmon_base.release()
    hwmon_base.assign(device_base)
    hwmon_base.append("hwmon")
    match io.list_names(hwmon_base.as_str()):
        Option.none:
            return -1000.0
        Option.some as payload:
            var names = payload.value
            defer: io.release_names(ref_of(names))
            var index: ptr_uint = 0
            while index < names.len():
                match names.at(index):
                    Option.some as entry:
                        var temp_path = string.String.create()
                        defer: temp_path.release()
                        temp_path.assign(hwmon_base.as_str())
                        temp_path.append("/")
                        temp_path.append(entry.value.as_str())
                        temp_path.append("/temp1_input")
                        match io.read_first_line(temp_path.as_str()):
                            Option.some as value:
                                var text = value.value
                                defer: text.release()
                                let raw = parse.parse_double(text.as_str())
                                if raw > 1000.0:
                                    return float<-(raw / 1000.0)
                                return float<-raw
                            Option.none:
                                pass
                    Option.none:
                        pass
                index += 1
    return -1000.0


## Start `nvidia-smi -lms 1000` once and read its lines without blocking the
## frame.  A one-second CSV stream costs one process and no per-sample syscall.
function start_nvidia_stream(state: ref[GpuState]) -> bool:
    let argv: array[str, 7] = (
        "nvidia-smi",
        "--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw",
        "--format=csv,noheader,nounits",
        "-i",
        "0",
        "-lms",
        "1000",
    )
    match process.spawn(argv.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            state.stream = payload.value
            state.streaming = true
            return true


## One `nvidia-smi` query, used only when the streaming child cannot start.
function query_nvidia_once(state: ref[GpuState]) -> bool:
    let argv: array[str, 5] = (
        "nvidia-smi",
        "--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw",
        "--format=csv,noheader,nounits",
        "-i",
        "0",
    )
    match process.capture(argv.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            var result = payload.value
            defer:
                result.stdout.release()
                result.stderr.release()
            if result.status.exit_code != 0:
                return false
            var lines = parse.Lines.create(result.stdout.as_str())
            match lines.next():
                Option.none:
                    return false
                Option.some as line:
                    return parse_nvidia_line(state, line.value)


function parse_nvidia_line(state: ref[GpuState], line: str) -> bool:
    var fields = zero[array[str, 6]]
    var start: ptr_uint = 0
    var count: int = 0
    while count < 6 and start <= line.len:
        var stop = start
        while stop < line.len and line.byte_at(stop) != ',':
            stop += 1
        fields[count] = line[start..stop].trim_ascii_whitespace()
        count += 1
        start = stop + 1
    if count < 6:
        return false
    if state.name.len() == 0:
        state.name.assign(fields[0])
    state.utilization = float<-parse.parse_double(fields[1])
    state.mem_used = parse.parse_ulong(fields[2]) * 1024 * 1024
    state.mem_total = parse.parse_ulong(fields[3]) * 1024 * 1024
    let temperature = parse.parse_double(fields[4])
    state.temp_c = if temperature > -100.0: float<-temperature else: -1000.0
    state.power_w = float<-parse.parse_double(fields[5])
    state.valid = true
    return true

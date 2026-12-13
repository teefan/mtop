## Optional GPU card.
##
## NVIDIA is read from a one-second `nvidia-smi -lms 1000` stream with the
## aggregate utilization, clocks, power, fan, and encoder/decoder fields; a
## one-shot query is the fallback when the stream cannot start.  AMD exposes
## live utilization and VRAM through sysfs and is read every sample.  A machine
## with neither simply has no GPU card.
##
## NVIDIA does not publish per-SM or per-tensor-core utilization through
## `nvidia-smi`; the 3D board's lane grid is an aggregate schematic.  Fields a
## card does not report are kept at their sentinel (-1 for floats, 0 for clocks)
## and hidden by the UI.

import data.io as io
import data.parse as parse
import history
import std.process as process
import std.string as string
import std.time as time

## One query for the whole card.  `power.limit` is the board limit, not the
## instantaneous draw, so the 3D power bar has a real denominator.
const NVIDIA_QUERY: str = (
    "--query-gpu=name,utilization.gpu,utilization.memory,memory.used,"
    + "memory.total,temperature.gpu,clocks.sm,clocks.mem,power.draw,"
    + "power.limit,fan.speed,utilization.encoder,utilization.decoder,"
    + "pstate,pcie.link.gen.gpucurrent,pcie.link.gen.gpumax,"
    + "pcie.link.width.current,pcie.link.width.max,power.draw.instant,"
    + "clocks.max.graphics,clocks.max.memory,"
    + "clocks_throttle_reasons.gpu_idle,"
    + "clocks_throttle_reasons.sw_power_cap,"
    + "clocks_throttle_reasons.sw_thermal_slowdown,"
    + "clocks_throttle_reasons.hw_thermal_slowdown"
)

## A separate stream because nvidia-smi accepts only one --query-* switch.
## Five seconds is plenty for a hover line and keeps the process idle.
const NVIDIA_CLIENTS_QUERY: str = "--query-compute-apps=pid,used_memory"

public enum GpuVendor: int
    none = 0
    nvidia = 1
    amd = 2

public struct GpuState:
    vendor: GpuVendor
    name: string.String
    card: string.String
    utilization: float
    mem_utilization: float
    mem_used: ulong
    mem_total: ulong
    temp_c: float
    sm_clock_mhz: int
    mem_clock_mhz: int
    power_w: float
    power_limit_w: float
    fan_percent: float
    encoder: float
    decoder: float
    power_instant_w: float
    pstate: int
    pcie_gen: int
    pcie_gen_max: int
    pcie_width: int
    pcie_width_max: int
    clock_graphics_max_mhz: int
    clock_memory_max_mhz: int
    throttle_idle: bool
    throttle_power: bool
    throttle_thermal: bool
    throttle_hw_thermal: bool
    valid: bool
    detected: bool
    countdown: int
    utilization_history: history.History
    streaming: bool
    stream: process.ChildProcess
    stream_buffer: string.String
    client_count: int
    client_memory: ulong
    client_first_pid: int
    client_last_pid: int
    client_updated_sec: ptr_int
    clients_streaming: bool
    clients_stream: process.ChildProcess
    clients_buffer: string.String


extending GpuState:
    public static function create() -> GpuState:
        return GpuState(
            vendor = GpuVendor.none,
            name = string.String.create(),
            card = string.String.create(),
            utilization = 0.0,
            mem_utilization = -1.0,
            mem_used = 0,
            mem_total = 0,
            temp_c = -1000.0,
            sm_clock_mhz = 0,
            mem_clock_mhz = 0,
            power_w = -1.0,
            power_limit_w = 0.0,
            fan_percent = -1.0,
            encoder = -1.0,
            decoder = -1.0,
            power_instant_w = -1.0,
            pstate = 0,
            pcie_gen = 0,
            pcie_gen_max = 0,
            pcie_width = 0,
            pcie_width_max = 0,
            clock_graphics_max_mhz = 0,
            clock_memory_max_mhz = 0,
            throttle_idle = false,
            throttle_power = false,
            throttle_thermal = false,
            throttle_hw_thermal = false,
            valid = false,
            detected = false,
            countdown = 0,
            utilization_history = history.History.create(),
            streaming = false,
            stream = zero[process.ChildProcess],
            stream_buffer = string.String.create(),
            client_count = 0,
            client_memory = 0,
            client_first_pid = 0,
            client_last_pid = 0,
            client_updated_sec = 0,
            clients_streaming = false,
            clients_stream = zero[process.ChildProcess],
            clients_buffer = string.String.create(),
        )

    public editable function release() -> void:
        if this.streaming:
            var child = this.stream
            let _ = child.kill(9)
            let _ = child.wait()
            this.streaming = false
        if this.clients_streaming:
            var child = this.clients_stream
            let _ = child.kill(9)
            let _ = child.wait()
            this.clients_streaming = false
        this.stream_buffer.release()
        this.clients_buffer.release()
        this.name.release()
        this.card.release()

    ## Idle is not a warning; power and thermal throttling are.
    public function throttled() -> bool:
        return (
            this.throttle_power
            or this.throttle_thermal
            or this.throttle_hw_thermal
        )

    public editable function refresh() -> void:
        if not this.detected:
            this.detect()
        if this.vendor == GpuVendor.none:
            return
        if this.vendor == GpuVendor.amd:
            this.read_amd()
        else if this.streaming:
            this.consume_stream()
            if this.clients_streaming:
                this.consume_clients_stream()
        else if this.countdown <= 0:
            if not query_nvidia_once(ref_of(this)):
                this.vendor = GpuVendor.none
                return
            this.countdown = 10
        this.countdown -= 1
        if (
            this.client_count > 0
            and time.now() - this.client_updated_sec > 15
        ):
            this.clear_clients()
        this.utilization_history.push(this.utilization)

    editable function detect() -> void:
        this.detected = true
        ## NVIDIA first: a hybrid laptop can also expose a tiny AMD iGPU, and
        ## the discrete card is the one the user wants on the card.
        if start_nvidia_stream(ref_of(this)):
            this.vendor = GpuVendor.nvidia
            let _ = start_nvidia_clients_stream(ref_of(this))
            return
        if query_nvidia_once(ref_of(this)) and this.valid:
            this.vendor = GpuVendor.nvidia
            let _ = start_nvidia_clients_stream(ref_of(this))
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

    editable function clear_clients() -> void:
        this.client_count = 0
        this.client_memory = 0
        this.client_first_pid = 0
        this.client_last_pid = 0
        this.client_updated_sec = 0

    editable function consume_clients_stream() -> void:
        match this.clients_stream.read_stdout(0):
            Result.failure as failure:
                var error = failure.error
                error.release()
                this.clients_streaming = false
                this.clear_clients()
            Result.success as payload:
                var result = payload.value
                if result.data.len() > 0:
                    this.clients_buffer.append(result.data.as_str())
                    this.consume_client_lines()
                if result.closed:
                    this.clients_streaming = false
                    this.clear_clients()
                result.data.release()

    editable function consume_client_lines() -> void:
        let text = this.clients_buffer.as_str()
        if text.len > 8192:
            this.clients_buffer.clear()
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
                    let _ = parse_compute_app_line(ref_of(this), line.value)
        let tail = text[last_newline + 1..text.len]
        var next = string.String.create()  # lint: ignore
        next.append(tail)
        this.clients_buffer.release()
        this.clients_buffer = next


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
    var mem_busy_path = string.String.create()
    defer: mem_busy_path.release()
    mem_busy_path.assign(base.as_str())
    mem_busy_path.append("mem_busy_percent")
    match io.read_first_line(mem_busy_path.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            state.mem_utilization = float<-parse.parse_double(text.as_str())
        Option.none:
            state.mem_utilization = -1.0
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
        NVIDIA_QUERY,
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


## A second, slower stream for the hover line.  It never feeds the animation.
function start_nvidia_clients_stream(state: ref[GpuState]) -> bool:
    if state.clients_streaming:
        return true
    let argv: array[str, 7] = (
        "nvidia-smi",
        NVIDIA_CLIENTS_QUERY,
        "--format=csv,noheader,nounits",
        "-i",
        "0",
        "-lms",
        "5000",
    )
    match process.spawn(argv.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            state.clients_stream = payload.value
            state.clients_streaming = true
            return true


## One `nvidia-smi` query, used only when the streaming child cannot start.
function query_nvidia_once(state: ref[GpuState]) -> bool:
    let argv: array[str, 5] = (
        "nvidia-smi",
        NVIDIA_QUERY,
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


## `[N/A]` is a real value on cards without a sensor or on laptops.  The UI
## hides a sentinel instead of drawing a zero as if it were measured.
function csv_number(text: str, fallback: float) -> float:
    if text.len == 0 or text.byte_at(0) == 91:
        return fallback
    return float<-parse.parse_double(text)


function csv_int(text: str, fallback: int) -> int:
    if text.len == 0 or text.byte_at(0) == 91:
        return fallback
    return parse.parse_int(text)


function csv_active(text: str) -> bool:
    return text.equal("Active")


## `pid, used_memory` in MiB.  nvidia-smi repeats the whole client list every
## `-lms` period; a duplicate first PID or a >4 s gap starts a new batch.
public function parse_compute_app_line(
    state: ref[GpuState],
    line: str,
) -> bool:
    var fields = zero[array[str, 2]]
    var start: ptr_uint = 0
    var count: int = 0
    while count < 2 and start <= line.len:
        var stop = start
        while stop < line.len and line.byte_at(stop) != ',':
            stop += 1
        fields[count] = line[start..stop].trim_ascii_whitespace()
        count += 1
        start = stop + 1
    if count < 2:
        return false
    let pid = parse.parse_int(fields[0])
    if pid <= 0:
        return false
    let mib = parse.parse_ulong(fields[1])
    let now = time.now()
    if (
        state.client_count > 0
        and (
            pid == state.client_first_pid
            or pid < state.client_last_pid
            or now - state.client_updated_sec > 4
        )
    ):
        state.client_count = 0
        state.client_memory = 0
    if state.client_count == 0:
        state.client_first_pid = pid
    state.client_last_pid = pid
    state.client_count += 1
    state.client_memory += mib * 1024 * 1024
    state.client_updated_sec = now
    return true


## `P8` -> 8; anything else -> 0.
public function parse_pstate(text: str) -> int:
    if text.len < 2 or text.byte_at(0) != 'P':
        return 0
    return parse.parse_int(text[1..text.len])


public function parse_nvidia_line(state: ref[GpuState], line: str) -> bool:
    var fields = zero[array[str, 25]]
    var start: ptr_uint = 0
    var count: int = 0
    while count < 25 and start <= line.len:
        var stop = start
        while stop < line.len and line.byte_at(stop) != ',':
            stop += 1
        fields[count] = line[start..stop].trim_ascii_whitespace()
        count += 1
        start = stop + 1
    if count < 25:
        return false
    if state.name.len() == 0:
        state.name.assign(fields[0])
    state.utilization = csv_number(fields[1], 0.0)
    state.mem_utilization = csv_number(fields[2], -1.0)
    state.mem_used = parse.parse_ulong(fields[3]) * 1024 * 1024
    state.mem_total = parse.parse_ulong(fields[4]) * 1024 * 1024
    state.temp_c = csv_number(fields[5], -1000.0)
    state.sm_clock_mhz = csv_int(fields[6], 0)
    state.mem_clock_mhz = csv_int(fields[7], 0)
    state.power_w = csv_number(fields[8], -1.0)
    state.power_limit_w = csv_number(fields[9], 0.0)
    state.fan_percent = csv_number(fields[10], -1.0)
    state.encoder = csv_number(fields[11], -1.0)
    state.decoder = csv_number(fields[12], -1.0)
    state.pstate = parse_pstate(fields[13])
    state.pcie_gen = csv_int(fields[14], 0)
    state.pcie_gen_max = csv_int(fields[15], 0)
    state.pcie_width = csv_int(fields[16], 0)
    state.pcie_width_max = csv_int(fields[17], 0)
    state.power_instant_w = csv_number(fields[18], -1.0)
    state.clock_graphics_max_mhz = csv_int(fields[19], 0)
    state.clock_memory_max_mhz = csv_int(fields[20], 0)
    state.throttle_idle = csv_active(fields[21])
    state.throttle_power = csv_active(fields[22])
    state.throttle_thermal = csv_active(fields[23])
    state.throttle_hw_thermal = csv_active(fields[24])
    state.valid = true
    return true

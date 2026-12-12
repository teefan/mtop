## CPU totals, per-core usage, frequency, and temperature.
##
## The state keeps the previous jiffy counters, so usage is a true delta and is
## independent of the sample interval.  The first refresh reports 0 % because
## there is no delta yet.

import data.io as io
import data.parse as parse
import history
import std.path as path
import std.string as string
import std.vec as vec

public const MAX_CORES: int = 256

public struct CpuTimes:
    user: ulong
    nice: ulong
    system: ulong
    idle: ulong
    iowait: ulong
    irq: ulong
    softirq: ulong
    steal: ulong
    guest: ulong
    guest_nice: ulong


extending CpuTimes:
    ## The denominator btop uses: user..steal.  Guest time is already included
    ## in user/nice on Linux, so adding it would double-count.
    public function total() -> ulong:
        return (
            this.user
            + this.nice
            + this.system
            + this.idle
            + this.iowait
            + this.irq
            + this.softirq
            + this.steal
        )

    public function idle_total() -> ulong:
        return this.idle + this.iowait


## Parse the numeric payload after the `cpu` or `cpuN` token.
public function parse_times(text: str) -> CpuTimes:
    var words = parse.Words.create(text)
    let _ = words.next()
    var values = zero[array[ulong, 10]]
    var index: ptr_uint = 0
    while index < 10:
        match words.next():
            Option.some as token:
                values[index] = parse.parse_ulong(token.value)
            Option.none:
                values[index] = 0
        index += 1
    return CpuTimes(
        user = values[0],
        nice = values[1],
        system = values[2],
        idle = values[3],
        iowait = values[4],
        irq = values[5],
        softirq = values[6],
        steal = values[7],
        guest = values[8],
        guest_nice = values[9],
    )


## `cpu12 ...` -> 12.  Returns -1 for the aggregate `cpu` line.
public function core_index(token: str) -> int:
    if token.len <= 3:
        return -1
    return parse.parse_int(token[3..token.len])

public struct CpuState:
    ## Aggregated percentages for the last refresh.
    total_percent: float
    cores: array[float, MAX_CORES]
    core_count: int
    freq_mhz: float
    temp_c: float
    sample_count: ptr_uint
    last_total_ticks: ulong
    total_history: history.History

    previous_total_ticks: ulong
    previous_idle_ticks: ulong
    previous_core_total: array[ulong, MAX_CORES]
    previous_core_idle: array[ulong, MAX_CORES]

    temperature_paths: vec.Vec[string.String]
    sensors_ready: bool


extending CpuState:
    public static function create() -> CpuState:
        return CpuState(
            total_percent = 0.0,
            cores = zero[array[float, MAX_CORES]],
            core_count = 1,
            freq_mhz = 0.0,
            temp_c = -1000.0,
            sample_count = 0,
            last_total_ticks = 0,
            total_history = history.History.create(),
            previous_total_ticks = 0,
            previous_idle_ticks = 0,
            previous_core_total = zero[array[ulong, MAX_CORES]],
            previous_core_idle = zero[array[ulong, MAX_CORES]],
            temperature_paths = vec.Vec[string.String].create(),
            sensors_ready = false,
        )

    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.temperature_paths.len():
            match this.temperature_paths.at(index):
                Option.some as payload:
                    var sensor = payload.value
                    sensor.release()
                Option.none:
                    pass
            index += 1
        this.temperature_paths.release()

    public editable function refresh() -> void:
        if not this.sensors_ready:
            this.discover_sensors()

        match io.read_text("/proc/stat"):
            Option.none:
                pass
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume_stat(page.as_str())

        this.freq_mhz = this.read_frequency(this.core_count)
        this.temp_c = this.read_temperature()
        this.total_history.push(this.total_percent)
        this.sample_count += 1

    ## Split out from `refresh` so the delta math can be read in one place.
    editable function consume_stat(text: str) -> void:
        var lines = parse.Lines.create(text)
        var current_total: ulong = 0
        var current_idle: ulong = 0
        var current_core_total = zero[array[ulong, MAX_CORES]]
        var current_core_idle = zero[array[ulong, MAX_CORES]]
        var count: int = 1
        var found_total = false

        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    if line.starts_with("cpu "):
                        let times = parse_times(line)
                        current_total = times.total()
                        current_idle = times.idle_total()
                        found_total = true
                    else if line.starts_with("cpu"):
                        var words = parse.Words.create(line)
                        match words.next():
                            Option.some as token:
                                let index = core_index(token.value)
                                if index >= 0 and index < MAX_CORES:
                                    let times = parse_times(line)
                                    current_core_total[index] = times.total()
                                    current_core_idle[index] = times.idle_total()
                                    if index + 1 > count:
                                        count = index + 1
                            Option.none:
                                pass

        if not found_total:
            return

        if this.sample_count > 0 and current_total > this.previous_total_ticks:
            let delta_total = current_total - this.previous_total_ticks
            let delta_idle = current_idle - this.previous_idle_ticks
            if delta_total > 0 and delta_idle <= delta_total:
                this.total_percent = (
                    (delta_total - delta_idle) * 100.0 / delta_total
                )
            else:
                this.total_percent = 0.0

            var index: int = 0
            while index < count:
                let core_total = current_core_total[index]
                let core_idle = current_core_idle[index]
                let previous_total = this.previous_core_total[index]
                let previous_idle = this.previous_core_idle[index]
                if core_total > previous_total:
                    let total_delta = core_total - previous_total
                    var idle_delta: ulong = 0
                    if core_idle >= previous_idle:
                        idle_delta = core_idle - previous_idle
                    if total_delta > 0 and idle_delta <= total_delta:
                        let busy = double<-(total_delta - idle_delta)
                        let denominator = double<-total_delta
                        this.cores[index] = float<-(busy * 100.0 / denominator)
                    else:
                        this.cores[index] = 0.0
                else:
                    this.cores[index] = 0.0
                index += 1

        this.core_count = count
        this.last_total_ticks = current_total
        this.previous_total_ticks = current_total
        this.previous_idle_ticks = current_idle
        var index: int = 0
        while index < count:
            this.previous_core_total[index] = current_core_total[index]
            this.previous_core_idle[index] = current_core_idle[index]
            index += 1

    ## Averages every `cpu MHz` line.  One `/proc/cpuinfo` read is cheaper than
    ## 32–256 sysfs opens, which matters on large machines.
    function read_frequency(core_count: int) -> float:
        let _ = core_count
        match io.read_text("/proc/cpuinfo"):
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                var lines = parse.Lines.create(page.as_str())
                var total: double = 0.0
                var count: int = 0
                while true:
                    match lines.next():
                        Option.none:
                            break
                        Option.some as line:
                            let value = line.value
                            if value.starts_with("cpu MHz"):
                                match parse.find(value, ":"):
                                    Option.some as colon:
                                        let rest = value[colon.value + 1..value.len]
                                        let number = parse.parse_double(rest)
                                        if number > 0.0:
                                            total += number
                                            count += 1
                                    Option.none:
                                        pass
                if count > 0:
                    return float<-(total / count)
            Option.none:
                pass
        ## Older kernels omit cpu MHz; the nominal scaling_cur_freq is in kHz.
        match io.read_text("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"):
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                let khz = parse.parse_double(page.as_str())
                if khz > 0.0:
                    return float<-(khz / 1000.0)
            Option.none:
                pass
        return 0.0

    ## Pick the CPU package sensor once.  `coretemp` on Intel exposes one
    ## `temp*_input` per core; the maximum is the package temperature the user
    ## recognizes.  `k10temp`/`zenpower` expose `Tctl` the same way.
    editable function discover_sensors() -> void:
        this.sensors_ready = true
        let hwmon = "/sys/class/hwmon"
        match io.list_names(hwmon):
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    let entry = names.get(index) else:
                        index += 1
                        continue
                    let entry_value = unsafe: read(entry)
                    var directory = path.join(hwmon, entry_value.as_str())
                    var sensor_name = string.String.create()
                    var name_path = path.join(directory.as_str(), "name")
                    match io.read_first_line(name_path.as_str()):
                        Option.some as value:
                            sensor_name = value.value
                        Option.none:
                            pass
                    let lower = sensor_name.as_str()
                    let wanted = (
                        lower.equal("coretemp")
                        or lower.equal("k10temp")
                        or lower.equal("zenpower")
                        or lower.equal("cpu_thermal")
                        or lower.equal("soc_thermal")
                    )
                    if wanted:
                        this.add_temp_inputs(directory.as_str())
                    sensor_name.release()
                    directory.release()
                    name_path.release()
                    index += 1
            Option.none:
                pass

        if this.temperature_paths.len() == 0:
            this.discover_thermal_zones()

    editable function add_temp_inputs(directory: str) -> void:
        match io.list_names(directory):
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as entry:
                            let name = entry.value.as_str()
                            if name.starts_with("temp") and name.ends_with("_input"):
                                let full = path.join(directory, name)
                                this.temperature_paths.push(full)
                        Option.none:
                            pass
                    index += 1
            Option.none:
                pass

    editable function discover_thermal_zones() -> void:
        let base = "/sys/class/thermal"
        match io.list_names(base):
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as entry:
                            let name = entry.value.as_str()
                            var keep = false
                            if name.starts_with("thermal_zone"):
                                var zone = path.join(base, name)
                                var kind_path = path.join(zone.as_str(), "type")
                                match io.read_first_line(kind_path.as_str()):
                                    Option.some as kind:
                                        var kind_text = kind.value
                                        let value = kind_text.as_str()
                                        if contains_text(value, "x86_pkg_temp"):
                                            keep = true
                                        if contains_text(value, "cpu"):
                                            keep = true
                                        if contains_text(value, "soc"):
                                            keep = true
                                        kind_text.release()
                                    Option.none:
                                        pass
                                kind_path.release()
                                if keep:
                                    let temp = path.join(zone.as_str(), "temp")
                                    this.temperature_paths.push(temp)
                                zone.release()
                        Option.none:
                            pass
                    index += 1
            Option.none:
                pass

    function read_temperature() -> float:
        var hottest: float = -1000.0
        var index: ptr_uint = 0
        while index < this.temperature_paths.len():
            match this.temperature_paths.at(index):
                Option.some as payload:
                    match io.read_first_line(payload.value.as_str()):
                        Option.some as value:
                            defer: value.value.release()
                            let raw = parse.parse_double(value.value.as_str())
                            if raw > hottest:
                                hottest = float<-raw
                        Option.none:
                            pass
                Option.none:
                    pass
            index += 1
        if hottest < -100.0:
            return -1000.0
        ## hwmon and thermal both report millidegrees.
        if hottest > 1000.0:
            return (hottest / 1000.0)
        return hottest


## Tiny ASCII-only substring test; `std.str` has no `str.contains`.
public function contains_text(haystack: str, needle: str) -> bool:
    return parse.find(haystack, needle).is_some()

## Battery percentage, charge state, and an estimated time remaining.

import data.io as io
import data.parse as parse
import std.string as string

public struct BatteryState:
    present: bool
    percent: float
    status: string.String
    power_w: float
    seconds_left: ulong
    energy_now: ulong
    energy_full: ulong
    detected: bool
    base_path: string.String

extending BatteryState:
    public static function create() -> BatteryState:
        return BatteryState(
            present = false,
            percent = -1.0,
            status = string.String.create(),
            power_w = 0.0,
            seconds_left = 0,
            energy_now = 0,
            energy_full = 0,
            detected = false,
            base_path = string.String.create(),
        )

    public editable function release() -> void:
        this.status.release()
        this.base_path.release()

    public editable function refresh() -> void:
        if not this.detected:
            this.detect()
        if not this.present:
            return

        var path_buffer: str_buffer[128]
        path_buffer.assign(this.base_path.as_str())
        path_buffer.append("/capacity")
        match io.read_first_line(path_buffer.as_str()):
            Option.some as value:
                var text = value.value
                defer: text.release()
                this.percent = float<-parse.parse_double(text.as_str())
            Option.none:
                this.percent = -1.0

        path_buffer.assign(this.base_path.as_str())
        path_buffer.append("/status")
        match io.read_first_line(path_buffer.as_str()):
            Option.some as value:
                this.status.release()
                this.status = value.value
            Option.none:
                this.status.release()
                this.status.assign("Unknown")

        this.energy_now = read_energy(base_path_of(this), "energy_now")
        this.energy_full = read_energy(base_path_of(this), "energy_full")
        var power = read_power(base_path_of(this))
        if power <= 0.0 and this.status.as_str().equal("Discharging"):
            power = 0.0
        this.power_w = power
        if power > 0.5 and this.energy_now > 0:
            let hours = double<-this.energy_now / 1000000.0 / double<-power
            this.seconds_left = ulong<-(hours * 3600.0)
        else:
            this.seconds_left = 0

    editable function detect() -> void:
        this.detected = true
        match io.list_names("/sys/class/power_supply"):
            Option.none:
                return
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as entry:
                            let name = entry.value.as_str()
                            if name.starts_with("BAT"):
                                this.base_path.release()
                                this.base_path.assign("/sys/class/power_supply/")
                                this.base_path.append(name)
                                this.present = true
                                return
                        Option.none:
                            pass
                    index += 1

function base_path_of(state: ref[BatteryState]) -> str:
    return state.base_path.as_str()

function read_energy(base_path: str, leaf: str) -> ulong:
    var path_buffer: str_buffer[128]
    path_buffer.assign(base_path)
    path_buffer.append("/")
    path_buffer.append(leaf)
    match io.read_first_line(path_buffer.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            return parse.parse_ulong(text.as_str())
        Option.none:
            return 0

function read_power(base_path: str) -> float:
    var path_buffer: str_buffer[128]
    path_buffer.assign(base_path)
    path_buffer.append("/power_now")
    match io.read_first_line(path_buffer.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            let microwatts = parse.parse_double(text.as_str())
            if microwatts > 0.0:
                return float<-(microwatts / 1000000.0)
        Option.none:
            pass
    path_buffer.assign(base_path)
    path_buffer.append("/current_now")
    match io.read_first_line(path_buffer.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            let microamps = parse.parse_double(text.as_str())
            if microamps > 0.0:
                ## Most laptop packs report around 11–15 V; 12 V is the honest
                ## middle for a wall estimate.
                return float<-(microamps / 1000000.0 * 12.0)
        Option.none:
            pass
    return 0.0

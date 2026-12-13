## Cached hardware sensors from hwmon and CPU throttle counters.
##
## Discovery reads hwmon names and labels once.  Each refresh reads only small
## cached sysfs files into fixed stack buffers; missing sensors stay absent and
## the board hides them.  Nothing here needs root.

import data.io as io
import data.parse as parse
import std.fs as fs
import std.mem.heap as heap
import std.path as path
import std.string as string
import std.sync as sync
import std.thread as thread
import std.vec as vec
import sys

public const MAX_CORES: int = 256
public const MAX_DIMMS: int = 8
public const MAX_FANS: int = 16
public const MAX_NVME: int = 8


struct NvmePaths:
    controller: int
    link_gen: int
    link_width: int
    paths: vec.Vec[string.String]


struct PcieLink:
    gen: int
    width: int


## Scalar copy published by the slow-sensor worker.
struct SlowData:
    dimm_count: int
    dimm_c: array[float, MAX_DIMMS]
    chipset_c: float
    vrm_c: float
    fan_rpm: float
    nvme_count: int
    nvme_controllers: array[int, MAX_NVME]
    nvme_c: array[float, MAX_NVME]
    nvme_link_gen: array[int, MAX_NVME]
    nvme_link_width: array[int, MAX_NVME]


struct SharedSlow:
    mutex: sync.Mutex
    stop: sync.AtomicUint
    data: SlowData


## Path caches for the banks whose reads can block.  Discovered once, then
## owned by the worker thread.
struct SlowContext:
    dimm_paths: vec.Vec[string.String]
    dimm_count: int
    chipset_path: string.String
    vrm_path: string.String
    fan_paths: vec.Vec[string.String]
    fan_count: int
    nvme_paths: vec.Vec[NvmePaths]
    shared: ptr[SharedSlow]?

public struct Sensors:
    ready: bool

    package_path: string.String
    package_c: float

    core_paths: vec.Vec[string.String]
    core_count: int
    core_c: array[float, MAX_CORES]

    logical_to_core: array[int, MAX_CORES]
    logical_count: int
    logical_c: array[float, MAX_CORES]

    dimm_count: int
    dimm_c: array[float, MAX_DIMMS]

    chipset_c: float
    vrm_c: float

    fan_rpm: float

    nvme_controllers: array[int, MAX_NVME]
    nvme_c: array[float, MAX_NVME]
    nvme_link_gen: array[int, MAX_NVME]
    nvme_link_width: array[int, MAX_NVME]
    nvme_count: int

    throttle_path: string.String
    throttle_count: ulong
    throttle_delta: ulong

    slow: SlowContext
    shared: ptr[SharedSlow]?
    worker: thread.Thread
    worker_started: bool


extending SlowData:
    static function create() -> SlowData:
        var data = SlowData(
            dimm_count = 0,
            dimm_c = zero[array[float, MAX_DIMMS]],
            chipset_c = -1000.0,
            vrm_c = -1000.0,
            fan_rpm = 0.0,
            nvme_count = 0,
            nvme_controllers = zero[array[int, MAX_NVME]],
            nvme_c = zero[array[float, MAX_NVME]],
            nvme_link_gen = zero[array[int, MAX_NVME]],
            nvme_link_width = zero[array[int, MAX_NVME]],
        )
        var index: int = 0
        while index < MAX_DIMMS:
            data.dimm_c[index] = -1000.0
            index += 1
        index = 0
        while index < MAX_NVME:
            data.nvme_c[index] = -1000.0
            index += 1
        return data


extending SlowContext:
    static function create() -> SlowContext:
        return SlowContext(
            dimm_paths = vec.Vec[string.String].create(),
            dimm_count = 0,
            chipset_path = string.String.create(),
            vrm_path = string.String.create(),
            fan_paths = vec.Vec[string.String].create(),
            fan_count = 0,
            nvme_paths = vec.Vec[NvmePaths].create(),
            shared = null,
        )

    editable function release() -> void:
        release_paths(ref_of(this.dimm_paths))
        this.chipset_path.release()
        this.vrm_path.release()
        release_paths(ref_of(this.fan_paths))
        var index: ptr_uint = 0
        while index < this.nvme_paths.len():
            match this.nvme_paths.at(index):
                Option.some as payload:
                    var entry = payload.value
                    release_paths(ref_of(entry.paths))
                Option.none:
                    pass
            index += 1
        this.nvme_paths.release()

    editable function discover_dimm(directory: str) -> void:
        if this.dimm_paths.len() >= ptr_uint<-MAX_DIMMS:
            return
        var input_path = path.join(directory, "temp1_input")
        defer: input_path.release()
        match io.read_first_line(input_path.as_str()):
            Option.some as value:
                var probe = value.value
                probe.release()
                this.dimm_paths.push(
                    string.String.from_str(input_path.as_str())
                )
                this.dimm_count = int<-this.dimm_paths.len()
            Option.none:
                pass

    editable function discover_board(
        directory: str,
        scan_temps: bool,
    ) -> void:
        match io.list_names(directory):
            Option.none:
                return
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as item:
                            this.consider_board_entry(
                                directory, item.value.as_str(), scan_temps
                            )
                        Option.none:
                            pass
                    index += 1

    editable function consider_board_entry(
        directory: str,
        name: str,
        scan_temps: bool,
    ) -> void:
        if (
            scan_temps
            and name.starts_with("temp")
            and name.ends_with("_input")
        ):
            this.consider_board_temp(directory, name)
        else if (
            scan_temps
            and name.starts_with("fan")
            and name.ends_with("_input")
        ):
            ## The labelled ASUS CPU fan is the stable one.  The unlabelled
            ## nct6798 fan/pwm banks can block for >80 ms on a read.
            this.add_fan(directory, name)

    editable function consider_board_temp(directory: str, name: str) -> void:
        let base = name[0..name.len - 6]
        var label_name = string.String.from_str(base)
        label_name.append("_label")
        var label_path = path.join(directory, label_name.as_str())
        label_name.release()
        var input_path = path.join(directory, name)
        match io.read_first_line(label_path.as_str()):
            Option.some as value:
                var label = value.value
                if parse.find(label.as_str(), "Chipset").is_some():
                    if this.chipset_path.len() == 0:
                        this.chipset_path.assign(input_path.as_str())
                else if parse.find(label.as_str(), "VRM").is_some():
                    if this.vrm_path.len() == 0:
                        this.vrm_path.assign(input_path.as_str())
                label.release()
            Option.none:
                pass
        label_path.release()
        input_path.release()

    editable function add_fan(directory: str, name: str) -> void:
        if this.fan_paths.len() >= ptr_uint<-MAX_FANS:
            return
        var full = path.join(directory, name)
        this.fan_paths.push(full)
        this.fan_count = int<-this.fan_paths.len()

    editable function discover_nvme(directory: str) -> void:
        if this.nvme_paths.len() >= ptr_uint<-MAX_NVME:
            return
        var device_path = path.join(directory, "device")
        defer: device_path.release()
        match fs.canonicalize(device_path.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return
            Result.success as payload:
                var resolved = payload.value
                defer: resolved.release()
                let controller = parse_nvme_index(resolved.as_str())
                if controller < 0:
                    return
                let pcie_link = read_pcie_link(resolved.as_str())
                var entry = NvmePaths(
                    controller = controller,
                    link_gen = pcie_link.gen,
                    link_width = pcie_link.width,
                    paths = vec.Vec[string.String].create(),
                )
                ## Composite temperature only.  Reading every NVMe temp input
                ## costs ~1.7 ms each on this machine and the extra sensors are
                ## not a better drive-wide thermal signal.
                var chosen = string.String.create()
                match io.list_names(directory):
                    Option.none:
                        pass
                    Option.some as names_payload:
                        var names = names_payload.value
                        defer: io.release_names(ref_of(names))
                        var index: ptr_uint = 0
                        while index < names.len():
                            match names.at(index):
                                Option.some as item:
                                    let name = item.value.as_str()
                                    if (
                                        name.starts_with("temp")
                                        and name.ends_with("_input")
                                    ):
                                        var full = path.join(directory, name)
                                        if name.equal("temp1_input"):
                                            chosen.release()
                                            chosen.assign(full.as_str())
                                        else if chosen.len() == 0:
                                            chosen.assign(full.as_str())
                                        full.release()
                                Option.none:
                                    pass
                            index += 1
                if chosen.len() > 0:
                    entry.paths.push(chosen)
                    this.nvme_paths.push(entry)
                else:
                    chosen.release()
                    entry.paths.release()


extending Sensors:
    public static function create() -> Sensors:
        var sensors = Sensors(
            ready = false,
            package_path = string.String.create(),
            package_c = -1000.0,
            core_paths = vec.Vec[string.String].create(),
            core_count = 0,
            core_c = zero[array[float, MAX_CORES]],
            logical_to_core = zero[array[int, MAX_CORES]],
            logical_count = 0,
            logical_c = zero[array[float, MAX_CORES]],
            dimm_count = 0,
            dimm_c = zero[array[float, MAX_DIMMS]],
            chipset_c = -1000.0,
            vrm_c = -1000.0,
            fan_rpm = 0.0,
            nvme_controllers = zero[array[int, MAX_NVME]],
            nvme_c = zero[array[float, MAX_NVME]],
            nvme_link_gen = zero[array[int, MAX_NVME]],
            nvme_link_width = zero[array[int, MAX_NVME]],
            nvme_count = 0,
            throttle_path = string.String.create(),
            throttle_count = 0,
            throttle_delta = 0,
            slow = SlowContext.create(),
            shared = null,
            worker = zero[thread.Thread],
            worker_started = false,
        )
        var index: int = 0
        while index < MAX_CORES:
            sensors.core_c[index] = -1000.0
            sensors.logical_c[index] = -1000.0
            sensors.logical_to_core[index] = -1
            index += 1
        sensors.apply_slow(SlowData.create())

        match sync.create_mutex():
            Result.success as payload:
                let shared = heap.must_alloc_zeroed[SharedSlow](1)
                unsafe:
                    read(shared).mutex = payload.value
                    read(shared).stop = sync.create_atomic_uint(0)
                    read(shared).data = SlowData.create()
                sensors.shared = shared
                sensors.slow.shared = shared
            Result.failure as failure:
                var error = failure.error
                error.release()
        return sensors

    public editable function release() -> void:
        this.signal_stop()
        var joined = true
        if this.worker_started:
            match this.worker.join():
                Result.success:
                    pass
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    joined = false
            this.worker_started = false
        if not joined:
            ## The worker may still touch the shared state and paths.  Leaking
            ## at process exit is safer than a use-after-free.
            return
        this.release_shared()
        this.package_path.release()
        release_paths(ref_of(this.core_paths))
        this.throttle_path.release()
        this.slow.release()
        this.ready = false

    editable function signal_stop() -> void:
        let shared = this.shared else:
            return
        var stop = unsafe: read(shared).stop
        stop.store(1)

    editable function release_shared() -> void:
        let shared = this.shared else:
            return
        var mutex = unsafe: read(shared).mutex
        mutex.release()
        var stop = unsafe: read(shared).stop
        stop.release()
        heap.release(unsafe: ptr[void]<-shared)
        this.shared = null
        this.slow.shared = null

    public editable function refresh() -> void:
        if not this.ready:
            this.discover()
            let first = this.read_slow()
            this.apply_slow(first)
            this.publish_slow(first)
            this.start_worker()
        else if this.worker_started:
            let data = this.poll_slow()
            this.apply_slow(data)
        else:
            let data = this.read_slow()
            this.apply_slow(data)

        this.package_c = read_celsius(this.package_path.as_str(), -1000.0)
        var index: int = 0
        while index < this.core_count:
            match this.core_paths.at(ptr_uint<-index):
                Option.some as payload:
                    this.core_c[index] = read_celsius(
                        payload.value.as_str(), -1000.0
                    )
                Option.none:
                    this.core_c[index] = -1000.0
            index += 1

        var logical: int = 0
        while logical < this.logical_count:
            let core = this.logical_to_core[logical]
            if core >= 0 and core < this.core_count:
                this.logical_c[logical] = this.core_c[core]
            else:
                this.logical_c[logical] = -1000.0
            logical += 1

        if this.throttle_path.len() > 0:
            let current = read_count(
                this.throttle_path.as_str(), this.throttle_count
            )
            if current >= this.throttle_count:
                this.throttle_delta = current - this.throttle_count
            else:
                this.throttle_delta = 0
            this.throttle_count = current

    function read_slow() -> SlowData:
        let context = unsafe: ptr[SlowContext]<-ptr_of(this.slow)
        return slow_read_ctx(context)

    function publish_slow(data: SlowData) -> void:
        let context = unsafe: ptr[SlowContext]<-ptr_of(this.slow)
        slow_publish_ctx(context, data)

    function poll_slow() -> SlowData:
        let shared = this.shared else:
            return SlowData.create()
        var mutex = unsafe: read(shared).mutex
        mutex.lock()
        let data = unsafe: read(shared).data
        mutex.unlock()
        return data

    editable function apply_slow(data: SlowData) -> void:
        this.dimm_count = data.dimm_count
        this.dimm_c = data.dimm_c
        this.chipset_c = data.chipset_c
        this.vrm_c = data.vrm_c
        this.fan_rpm = data.fan_rpm
        this.nvme_count = data.nvme_count
        this.nvme_controllers = data.nvme_controllers
        this.nvme_c = data.nvme_c
        this.nvme_link_gen = data.nvme_link_gen
        this.nvme_link_width = data.nvme_link_width

    editable function start_worker() -> void:
        if this.worker_started or this.shared == null:
            return
        let context = unsafe: ptr[SlowContext]<-ptr_of(this.slow)
        match thread.spawn_raw(
            slow_worker_entry, unsafe: ptr[void]<-context,
        ):
            Result.success as payload:
                this.worker = payload.value
                this.worker_started = true
            Result.failure as failure:
                var error = failure.error
                error.release()

    public function logical_core_temp(index: int) -> float:
        if index < 0 or index >= this.logical_count:
            return -1000.0
        return this.logical_c[index]

    public function dimm_temp(index: int) -> float:
        if index < 0 or index >= this.dimm_count:
            return -1000.0
        return this.dimm_c[index]

    public function dimm_min() -> float:
        var result: float = -1000.0
        var found = false
        var index: int = 0
        while index < this.dimm_count:
            let value = this.dimm_c[index]
            if value > -100.0:
                if not found or value < result:
                    result = value
                    found = true
            index += 1
        return result

    public function dimm_max() -> float:
        var result: float = -1000.0
        var index: int = 0
        while index < this.dimm_count:
            let value = this.dimm_c[index]
            if value > result:
                result = value
            index += 1
        return result

    public function nvme_temp(name: str) -> float:
        let controller = parse_nvme_index(name)
        if controller < 0:
            return -1000.0
        var index: int = 0
        while index < this.nvme_count:
            if this.nvme_controllers[index] == controller:
                return this.nvme_c[index]
            index += 1
        return -1000.0

    public function nvme_gen_for(name: str) -> int:
        let controller = parse_nvme_index(name)
        if controller < 0:
            return 0
        var index: int = 0
        while index < this.nvme_count:
            if this.nvme_controllers[index] == controller:
                return this.nvme_link_gen[index]
            index += 1
        return 0

    public function nvme_width_for(name: str) -> int:
        let controller = parse_nvme_index(name)
        if controller < 0:
            return 0
        var index: int = 0
        while index < this.nvme_count:
            if this.nvme_controllers[index] == controller:
                return this.nvme_link_width[index]
            index += 1
        return 0

    public function hottest_core() -> float:
        var result: float = -1000.0
        var index: int = 0
        while index < this.core_count:
            if this.core_c[index] > result:
                result = this.core_c[index]
            index += 1
        return result

    public function hottest_package() -> float:
        if this.package_c > -100.0:
            return this.package_c
        return this.hottest_core()

    editable function discover() -> void:
        this.ready = true
        match io.list_names("/sys/class/hwmon"):
            Option.none:
                pass
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as item:
                            this.discover_one(item.value.as_str())
                        Option.none:
                            pass
                    index += 1
        this.discover_topology()
        this.discover_throttle()

    editable function discover_one(name: str) -> void:
        var directory = path.join("/sys/class/hwmon", name)
        defer: directory.release()
        var name_path = path.join(directory.as_str(), "name")
        defer: name_path.release()
        var sensor_name = string.String.create()
        defer: sensor_name.release()
        match io.read_first_line(name_path.as_str()):
            Option.some as value:
                sensor_name = value.value
            Option.none:
                return
        if sensor_name.as_str().equal("coretemp"):
            this.discover_coretemp(directory.as_str())
        else if sensor_name.as_str().equal("nvme"):
            this.slow.discover_nvme(directory.as_str())
        else if sensor_name.as_str().equal("jc42"):
            this.slow.discover_dimm(directory.as_str())
        else:
            ## Only the ASUS EC has the labelled Chipset/VRM sensors.  Scanning
            ## every nct6798 temperature is both unnecessary and expensive: the
            ## first read initializes the EC/ISA path for >100 ms.
            let scan_temps = (
                sensor_name.as_str().equal("asusec")
                or sensor_name.as_str().equal("asus")
            )
            this.slow.discover_board(directory.as_str(), scan_temps)

    editable function discover_coretemp(directory: str) -> void:
        match io.list_names(directory):
            Option.none:
                return
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as item:
                            let name = item.value.as_str()
                            if (
                                name.starts_with("temp")
                                and name.ends_with("_input")
                            ):
                                this.consider_core_input(directory, name)
                        Option.none:
                            pass
                    index += 1
        this.core_count = int<-this.core_paths.len()

    editable function consider_core_input(directory: str, name: str) -> void:
        let base = name[0..name.len - 6]
        var label_name = string.String.from_str(base)
        label_name.append("_label")
        var label_path = path.join(directory, label_name.as_str())
        label_name.release()
        var input_path = path.join(directory, name)
        match io.read_first_line(label_path.as_str()):
            Option.some as value:
                var label = value.value
                let core = parse_core_label(label.as_str())
                if core >= 0:
                    this.set_core_path(core, input_path.as_str())
                else if (
                    label.as_str().starts_with("Package")
                    or label.as_str().starts_with("Tctl")
                    or label.as_str().starts_with("Tdie")
                ):
                    if this.package_path.len() == 0:
                        this.package_path.assign(input_path.as_str())
                label.release()
            Option.none:
                pass
        label_path.release()
        input_path.release()

    editable function set_core_path(index: int, value: str) -> void:
        while this.core_paths.len() <= ptr_uint<-index:
            this.core_paths.push(string.String.create())
        let pointer = this.core_paths.get(ptr_uint<-index) else:
            return
        unsafe:
            read(pointer).release()
            read(pointer).assign(value)

    editable function discover_topology() -> void:
        match io.list_names("/sys/devices/system/cpu"):
            Option.none:
                pass
            Option.some as payload:
                var names = payload.value
                defer: io.release_names(ref_of(names))
                var index: ptr_uint = 0
                while index < names.len():
                    match names.at(index):
                        Option.some as item:
                            this.consider_logical_cpu(item.value.as_str())
                        Option.none:
                            pass
                    index += 1
        if this.logical_count == 0:
            this.logical_count = this.core_count
            var index: int = 0
            while index < this.logical_count:
                this.logical_to_core[index] = index
                index += 1

    editable function consider_logical_cpu(name: str) -> void:
        if not name.starts_with("cpu") or name.len <= 3:
            return
        if not is_digit(name.byte_at(3)):
            return
        let logical = parse.parse_int(name[3..name.len])
        if logical < 0 or logical >= MAX_CORES:
            return
        var cpu_dir = path.join("/sys/devices/system/cpu", name)
        var core_path = path.join(cpu_dir.as_str(), "topology/core_id")
        match io.read_first_line(core_path.as_str()):
            Option.some as value:
                var text = value.value
                let core = parse.parse_int(text.as_str())
                if core >= 0:
                    this.logical_to_core[logical] = core
                    if logical + 1 > this.logical_count:
                        this.logical_count = logical + 1
                text.release()
            Option.none:
                pass
        core_path.release()
        cpu_dir.release()

    editable function discover_throttle() -> void:
        this.throttle_path.assign(
            "/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count"
        )
        this.throttle_count = read_count(this.throttle_path.as_str(), 0)
        this.throttle_delta = 0


## "Core 7" -> 7; "Package id 0" and anything else -> -1.
public function parse_core_label(label: str) -> int:
    if not label.starts_with("Core "):
        return -1
    return parse.parse_int(label[5..label.len])


## Last `nvmeN` component in a resolved sysfs path.  -1 when absent.  The path
## contains both the driver directory (`/nvme/`) and the controller (`nvme0`),
## so the last occurrence is the one that matters.
public function parse_nvme_index(text: str) -> int:
    var search: ptr_uint = 0
    var last: int = -1
    while search < text.len:
        match parse.find(text[search..text.len], "nvme"):
            Option.none:
                break
            Option.some as found:
                let absolute = search + found.value
                last = int<-absolute
                search = absolute + 4
    if last < 0:
        return -1
    let start = ptr_uint<-last + 4
    if start >= text.len or not is_digit(text.byte_at(start)):
        return -1
    return parse.parse_int(text[start..text.len])


## `8.0 GT/s PCIe` -> 3, `2.5 GT/s PCIe` -> 1, absent -> 0.
public function parse_pcie_gen(text: str) -> int:
    let speed = parse.parse_double(text)
    if speed >= 32.0:
        return 5
    if speed >= 16.0:
        return 4
    if speed >= 8.0:
        return 3
    if speed >= 5.0:
        return 2
    if speed >= 2.5:
        return 1
    return 0


## `x4` -> 4.
public function parse_pcie_width(text: str) -> int:
    match parse.find(text, "x"):
        Option.none:
            return 0
        Option.some as found:
            return parse.parse_int(text[found.value + 1..text.len])


## 35 °C is idle, 90 °C is saturated.  Absent sensors return 0.
public function temperature_level(celsius: float) -> float:
    if celsius < -100.0:
        return 0.0
    if celsius <= 35.0:
        return 0.0
    if celsius >= 90.0:
        return 1.0
    return (celsius - 35.0) / 55.0


function slow_read_ctx(context_ptr: ptr[SlowContext]) -> SlowData:
    let context = unsafe: read(context_ptr)
    var data = SlowData.create()

    data.dimm_count = context.dimm_count
    var index: int = 0
    while index < context.dimm_count:
        match context.dimm_paths.at(ptr_uint<-index):
            Option.some as payload:
                data.dimm_c[index] = read_celsius(
                    payload.value.as_str(), -1000.0
                )
            Option.none:
                data.dimm_c[index] = -1000.0
        index += 1

    data.chipset_c = read_celsius(context.chipset_path.as_str(), -1000.0)
    data.vrm_c = read_celsius(context.vrm_path.as_str(), -1000.0)

    var hottest_fan: float = 0.0
    index = 0
    while index < context.fan_count:
        match context.fan_paths.at(ptr_uint<-index):
            Option.some as payload:
                let value = read_value(payload.value.as_str(), 0.0)
                if value > hottest_fan:
                    hottest_fan = value
            Option.none:
                pass
        index += 1
    data.fan_rpm = hottest_fan

    data.nvme_count = 0
    index = 0
    while index < context.nvme_paths.len() and index < ptr_uint<-MAX_NVME:
        match context.nvme_paths.at(ptr_uint<-index):
            Option.some as payload:
                let entry = payload.value
                var hottest: float = -1000.0
                var path_index: ptr_uint = 0
                while path_index < entry.paths.len():
                    match entry.paths.at(path_index):
                        Option.some as path_item:
                            let value = read_celsius(
                                path_item.value.as_str(), -1000.0
                            )
                            if value > hottest:
                                hottest = value
                        Option.none:
                            pass
                    path_index += 1
                data.nvme_controllers[index] = entry.controller
                data.nvme_c[index] = hottest
                data.nvme_link_gen[index] = entry.link_gen
                data.nvme_link_width[index] = entry.link_width
                data.nvme_count = int<-index + 1
            Option.none:
                pass
        index += 1
    return data


function slow_publish_ctx(
    context_ptr: ptr[SlowContext],
    data: SlowData,
) -> void:
    let shared = unsafe: read(context_ptr).shared else:
        return
    var mutex = unsafe: read(shared).mutex
    mutex.lock()
    unsafe: read(shared).data = data
    mutex.unlock()


function slow_worker_entry(arg: ptr[void]) -> void:
    let context = unsafe: ptr[SlowContext]<-arg
    var tick: int = 0
    while true:
        let shared = unsafe: read(context).shared else:
            return
        var stop = unsafe: read(shared).stop
        if stop.load() != 0:
            return
        thread.sleep_ms(100)
        tick += 1
        if tick >= 10:
            tick = 0
            let data = slow_read_ctx(context)
            slow_publish_ctx(context, data)


function read_pcie_link(resolved: str) -> PcieLink:
    let parent = path.dirname(resolved)
    let pci_dir = path.dirname(parent)
    var speed_path = path.join(pci_dir, "current_link_speed")
    var width_path = path.join(pci_dir, "current_link_width")
    var result = PcieLink(gen = 0, width = 0)
    match io.read_first_line(speed_path.as_str()):
        Option.some as value:
            var text = value.value
            result.gen = parse_pcie_gen(text.as_str())
            text.release()
        Option.none:
            pass
    match io.read_first_line(width_path.as_str()):
        Option.some as value:
            var text = value.value
            result.width = parse_pcie_width(text.as_str())
            text.release()
        Option.none:
            pass
    speed_path.release()
    width_path.release()
    return result


function read_value(value_path: str, fallback: float) -> float:
    if value_path.len == 0:
        return fallback
    var raw = zero[array[char, 32]]
    let length = sys.read_file(
        value_path, ptr_of(raw[0]), raw.as_span().len
    )
    if length == 0:
        return fallback
    let text = unsafe: str(data = ptr_of(raw[0]), len = length)
    return float<-parse.parse_double(text)


## hwmon temperature inputs are millidegrees Celsius.  Scale the fallback too
## so a missing sensor still returns the -1000 sentinel.
function read_celsius(value_path: str, fallback: float) -> float:
    let raw = read_value(value_path, fallback * 1000.0)
    return raw / 1000.0


function read_count(value_path: str, fallback: ulong) -> ulong:
    if value_path.len == 0:
        return fallback
    var raw = zero[array[char, 32]]
    let length = sys.read_file(
        value_path, ptr_of(raw[0]), raw.as_span().len
    )
    if length == 0:
        return fallback
    let text = unsafe: str(data = ptr_of(raw[0]), len = length)
    return parse.parse_ulong(text)


function release_paths(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        match values.at(index):
            Option.some as payload:
                var value = payload.value
                value.release()
            Option.none:
                pass
        index += 1
    values.release()


function is_digit(value: ubyte) -> bool:
    return value >= 48 and value <= 57

## Real filesystems, their capacity, and disk I/O.
##
## The mount list is rebuilt every ten seconds; capacity and I/O rates refresh
## every sample.  Only the devices backing a shown mount contribute to the
## aggregate rate, and mounts sharing one device (btrfs subvolumes) count once,
## so partitions, subvolumes, and loop devices are not double-counted.
##
## Mounts are also grouped into physical drives by base device for the 3D
## board.  The block device's udev record supplies the model and bus, so a
## USB-SATA bridge is external even when it reports an ATA identity.

import data.io as io
import data.parse as parse
import history
import std.path as path
import std.string as string
import std.vec as vec
import sys

public const MAX_SHOWN_DISKS: int = 32
public const MAX_DRIVES: int = 8

const RESCAN_SAMPLES: int = 10

public enum DriveKind: int
    nvme = 0
    sata = 1
    usb = 2
    other = 3

public struct Mount:
    name: string.String
    mount_point: string.String
    device: string.String
    fstype: string.String
    total: ulong
    free: ulong
    available: ulong
    used: ulong
    used_percent: float
    read_rate: double
    write_rate: double
    previous_read: ulong
    previous_write: ulong
    has_io: bool

public struct PartitionUse:
    device: string.String
    total: ulong
    used: ulong

public struct Drive:
    name: string.String
    model: string.String
    kind: DriveKind
    is_external: bool
    total: ulong
    used: ulong
    used_percent: float
    mount_count: int
    partitions: vec.Vec[PartitionUse]

public struct DeviceIo:
    name: string.String
    read_bytes: ulong
    write_bytes: ulong
    read_ops: ulong
    write_ops: ulong
    in_flight: ulong
    io_ticks_ms: ulong
    weighted_ms: ulong
    read_rate: double
    write_rate: double
    read_iops: double
    write_iops: double
    busy_percent: float
    await_ms: float
    previous_read_bytes: ulong
    previous_write_bytes: ulong
    previous_read_ops: ulong
    previous_write_ops: ulong
    previous_io_ticks: ulong
    previous_weighted: ulong
    has_history: bool

## Read-only activity for one block device.  The board asks for this by name;
## no owned strings and no storage internals escape.  `valid` is false when the
## device has no runtime counters yet (for example the first sample).
public struct DeviceActivity:
    read_rate: double
    write_rate: double
    read_iops: double
    write_iops: double
    in_flight: ulong
    busy_percent: float
    await_ms: float
    valid: bool


extending DeviceActivity:
    public static function empty() -> DeviceActivity:
        return DeviceActivity(
            read_rate = 0.0,
            write_rate = 0.0,
            read_iops = 0.0,
            write_iops = 0.0,
            in_flight = 0,
            busy_percent = 0.0,
            await_ms = 0.0,
            valid = false,
        )

public struct DriveIdentity:
    name: string.String
    model: string.String
    is_external: bool

public struct DiskState:
    mounts: vec.Vec[Mount]
    drives: vec.Vec[Drive]
    devices: vec.Vec[DeviceIo]
    identities: vec.Vec[DriveIdentity]
    read_history: history.History
    write_history: history.History
    read_rate: double
    write_rate: double
    read_iops: double
    write_iops: double
    scan_countdown: int
    drives_dirty: bool


extending DiskState:
    public static function create() -> DiskState:
        return DiskState(
            mounts = vec.Vec[Mount].create(),
            drives = vec.Vec[Drive].create(),
            devices = vec.Vec[DeviceIo].create(),
            identities = vec.Vec[DriveIdentity].create(),
            read_history = history.History.create(),
            write_history = history.History.create(),
            read_rate = 0.0,
            write_rate = 0.0,
            read_iops = 0.0,
            write_iops = 0.0,
            scan_countdown = 0,
            drives_dirty = true,
        )

    public editable function release() -> void:
        this.release_mounts()
        this.release_drives()
        this.release_devices()
        this.release_identities()

    editable function release_mounts() -> void:
        var index: ptr_uint = 0
        while index < this.mounts.len():
            match this.mounts.at(index):
                Option.some as payload:
                    var mount = payload.value
                    mount.name.release()
                    mount.mount_point.release()
                    mount.device.release()
                    mount.fstype.release()
                Option.none:
                    pass
            index += 1
        this.mounts.release()

    editable function release_devices() -> void:
        var index: ptr_uint = 0
        while index < this.devices.len():
            match this.devices.at(index):
                Option.some as payload:
                    var device = payload.value
                    device.name.release()
                Option.none:
                    pass
            index += 1
        this.devices.release()

    editable function release_drives() -> void:
        var index: ptr_uint = 0
        while index < this.drives.len():
            match this.drives.at(index):
                Option.some as payload:
                    var drive = payload.value
                    drive.name.release()
                    drive.model.release()
                    release_partitions(ref_of(drive.partitions))
                Option.none:
                    pass
            index += 1
        this.drives.release()

    editable function release_identities() -> void:
        var index: ptr_uint = 0
        while index < this.identities.len():
            match this.identities.at(index):
                Option.some as payload:
                    var identity = payload.value
                    identity.name.release()
                    identity.model.release()
                Option.none:
                    pass
            index += 1
        this.identities.release()

    public editable function refresh(dt: double) -> void:
        let elapsed = if dt > 0.01: dt else: 1.0
        if this.scan_countdown <= 0:
            this.scan_mounts()
            this.scan_countdown = RESCAN_SAMPLES
        this.scan_countdown -= 1

        this.consume_diskstats(elapsed)
        this.update_mounts(elapsed)
        if this.drives_dirty:
            this.rebuild_drives()
            this.drives_dirty = false
        this.update_device_totals()
        this.read_history.push(float<-this.read_rate)
        this.write_history.push(float<-this.write_rate)

    ## `/proc/self/mounts` is the authoritative list for the current namespace.
    editable function scan_mounts() -> void:
        this.release_mounts()
        this.drives_dirty = true
        this.scan_countdown = RESCAN_SAMPLES
        match io.read_text("/proc/self/mounts"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                var lines = parse.Lines.create(page.as_str())
                while true:
                    match lines.next():
                        Option.none:
                            break
                        Option.some as line:
                            this.consider_mount(line.value)

    editable function consider_mount(line: str) -> void:
        var words = parse.Words.create(line)
        var fields = zero[array[str, 3]]
        var count: int = 0
        while count < 3:
            match words.next():
                Option.some as token:
                    fields[count] = token.value
                Option.none:
                    break
            count += 1
        if count < 3:
            return
        let device = fields[0]
        let mount_point = fields[1]
        let fstype = fields[2]
        if not wanted_mount(device, mount_point, fstype):
            return

        var decoded = parse.unescape_mount(mount_point)
        defer: decoded.release()
        if this.has_mount(decoded.as_str()):
            return

        let label = mount_label(decoded.as_str())
        let mount = Mount(
            name = label,
            mount_point = string.String.from_str(decoded.as_str()),
            device = string.String.from_str(device),
            fstype = string.String.from_str(fstype),
            total = 0,
            free = 0,
            available = 0,
            used = 0,
            used_percent = 0.0,
            read_rate = 0.0,
            write_rate = 0.0,
            previous_read = 0,
            previous_write = 0,
            has_io = false,
        )
        this.mounts.push(mount)
        if this.mounts.len() > MAX_SHOWN_DISKS:
            match this.mounts.pop():
                Option.some as payload:
                    var dead = payload.value
                    dead.name.release()
                    dead.mount_point.release()
                    dead.device.release()
                    dead.fstype.release()
                Option.none:
                    pass

    function has_mount(mount_point: str) -> bool:
        var index: ptr_uint = 0
        while index < this.mounts.len():
            match this.mounts.at(index):
                Option.some as payload:
                    if payload.value.mount_point.as_str().equal(mount_point):
                        return true
                Option.none:
                    pass
            index += 1
        return false

    ## Read `/proc/diskstats` once and keep the new counters for next time.
    ## Mounted devices are resolved during `update_mounts`.
    editable function consume_diskstats(elapsed: double) -> void:
        match io.read_text("/proc/diskstats"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume_diskstats_text(page.as_str(), elapsed)

    ## Same parser over a caller-supplied page.  The tests drive this with
    ## synthetic counters so they do not depend on the host's disks.
    public editable function consume_diskstats_text(
        text: str,
        elapsed: double,
    ) -> void:
        ## Ownership moves into `this.devices`; the linter cannot see it.
        var next = vec.Vec[DeviceIo].create()  # lint: ignore
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as line:
                    match this.parse_diskstat_line(line.value):
                        Option.some as parsed:
                            var device = parsed.value
                            this.measure_device(ref_of(device), elapsed)
                            next.push(device)
                        Option.none:
                            pass
        this.release_devices()
        this.devices = next

    ## `/proc/diskstats` after the device name: reads completed, reads merged,
    ## sectors read, ms reading, writes completed, writes merged, sectors
    ## written, ms writing, I/Os in flight, ms doing I/O, weighted ms.
    public function parse_diskstat_line(line: str) -> Option[DeviceIo]:
        var words = parse.Words.create(line)
        let _ = words.next()
        let _ = words.next()
        match words.next():
            Option.none:
                return Option[DeviceIo].none
            Option.some as name_token:
                var values = zero[array[ulong, 11]]
                var field: int = 0
                while field < 11:
                    match words.next():
                        Option.some as token:
                            values[field] = parse.parse_ulong(token.value)
                        Option.none:
                            break
                    field += 1
                return Option[DeviceIo].some(value = DeviceIo(
                    name = string.String.from_str(name_token.value),
                    read_bytes = values[2] * 512,
                    write_bytes = values[6] * 512,
                    read_ops = values[0],
                    write_ops = values[4],
                    in_flight = values[8],
                    io_ticks_ms = values[9],
                    weighted_ms = values[10],
                    read_rate = 0.0,
                    write_rate = 0.0,
                    read_iops = 0.0,
                    write_iops = 0.0,
                    busy_percent = 0.0,
                    await_ms = 0.0,
                    previous_read_bytes = 0,
                    previous_write_bytes = 0,
                    previous_read_ops = 0,
                    previous_write_ops = 0,
                    previous_io_ticks = 0,
                    previous_weighted = 0,
                    has_history = false,
                ))

    ## Compare the new raw counters with the previous sample.  A reset counter
    ## is treated as zero traffic rather than a wrap-sized spike.
    editable function measure_device(
        device: ref[DeviceIo],
        elapsed: double,
    ) -> void:
        var index: ptr_uint = 0
        while index < this.devices.len():
            match this.devices.at(index):
                Option.some as payload:
                    let previous = payload.value
                    if previous.name.as_str().equal(device.name.as_str()):
                        device.previous_read_bytes = previous.read_bytes
                        device.previous_write_bytes = previous.write_bytes
                        device.previous_read_ops = previous.read_ops
                        device.previous_write_ops = previous.write_ops
                        device.previous_io_ticks = previous.io_ticks_ms
                        device.previous_weighted = previous.weighted_ms
                        device.has_history = true
                        break
                Option.none:
                    pass
            index += 1

        if not device.has_history:
            device.previous_read_bytes = device.read_bytes
            device.previous_write_bytes = device.write_bytes
            device.previous_read_ops = device.read_ops
            device.previous_write_ops = device.write_ops
            device.previous_io_ticks = device.io_ticks_ms
            device.previous_weighted = device.weighted_ms
            return

        let read_delta = counter_delta(device.read_bytes, device.previous_read_bytes)
        let write_delta = counter_delta(
            device.write_bytes, device.previous_write_bytes
        )
        let read_ops = counter_delta(device.read_ops, device.previous_read_ops)
        let write_ops = counter_delta(device.write_ops, device.previous_write_ops)
        let io_delta = counter_delta(device.io_ticks_ms, device.previous_io_ticks)
        let weighted_delta = counter_delta(
            device.weighted_ms, device.previous_weighted
        )
        device.read_rate = double<-read_delta / elapsed
        device.write_rate = double<-write_delta / elapsed
        device.read_iops = double<-read_ops / elapsed
        device.write_iops = double<-write_ops / elapsed
        device.busy_percent = float<-(
            double<-io_delta * 100.0 / (elapsed * 1000.0)
        )
        if device.busy_percent > 100.0:
            device.busy_percent = 100.0
        let completed = read_ops + write_ops
        if completed > 0:
            device.await_ms = float<-(
                double<-weighted_delta / double<-completed
            )
        else:
            device.await_ms = 0.0

    ## Sum mounted physical drives once for the aggregate packet stream.
    editable function update_device_totals() -> void:
        this.read_iops = 0.0
        this.write_iops = 0.0
        var index: ptr_uint = 0
        while index < this.drives.len():
            match this.drives.at(index):
                Option.some as payload:
                    let activity = this.activity_for(payload.value.name.as_str())
                    if activity.valid:
                        this.read_iops += activity.read_iops
                        this.write_iops += activity.write_iops
                Option.none:
                    pass
            index += 1

    public function activity_for(name: str) -> DeviceActivity:
        var index: ptr_uint = 0
        while index < this.devices.len():
            match this.devices.at(index):
                Option.some as payload:
                    let device = payload.value
                    if device.name.as_str().equal(name):
                        return DeviceActivity(
                            read_rate = device.read_rate,
                            write_rate = device.write_rate,
                            read_iops = device.read_iops,
                            write_iops = device.write_iops,
                            in_flight = device.in_flight,
                            busy_percent = device.busy_percent,
                            await_ms = device.await_ms,
                            valid = device.has_history,
                        )
                Option.none:
                    pass
            index += 1
        return DeviceActivity.empty()

    editable function update_mounts(elapsed: double) -> void:
        this.read_rate = 0.0
        this.write_rate = 0.0
        var index: ptr_uint = 0
        while index < this.mounts.len():
            match this.mounts.at(index):
                Option.some as payload:
                    var mount = payload.value
                    this.update_capacity(ref_of(mount))
                    this.update_mount_io(ref_of(mount), elapsed)
                    let pointer = this.mounts.get(index) else:
                        return
                    unsafe:
                        read(pointer) = mount
                Option.none:
                    pass
            index += 1
        this.aggregate_io()

    ## Sum each backing device once.  A btrfs filesystem mounted at four
    ## subvolumes reports the same device deltas four times; the HUD and the
    ## board pulses should follow the disk, not the mount count.
    editable function aggregate_io() -> void:
        var index: ptr_uint = 0
        while index < this.mounts.len():
            match this.mounts.at(index):
                Option.some as payload:
                    let mount = payload.value
                    if not this.device_seen_before(index, mount.device.as_str()):
                        this.read_rate += mount.read_rate
                        this.write_rate += mount.write_rate
                Option.none:
                    pass
            index += 1

    function device_seen_before(index: ptr_uint, device: str) -> bool:
        var prior: ptr_uint = 0
        while prior < index:
            match this.mounts.at(prior):
                Option.some as payload:
                    if payload.value.device.as_str().equal(device):
                        return true
                Option.none:
                    pass
            prior += 1
        return false

    editable function update_capacity(mount: ref[Mount]) -> void:
        let fs = sys.filesystem_for(mount.mount_point.as_str())
        if not fs.ok:
            return
        mount.total = fs.total
        mount.free = fs.free
        mount.available = fs.available
        if fs.total >= fs.free:
            mount.used = fs.total - fs.free
        else:
            mount.used = 0
        if fs.total > 0:
            mount.used_percent = (
                mount.used * 100.0 / fs.total
            )
        else:
            mount.used_percent = 0.0

    editable function update_mount_io(mount: ref[Mount], elapsed: double) -> void:
        mount.read_rate = 0.0
        mount.write_rate = 0.0
        var base = string.String.from_str(path.basename(mount.device.as_str()))
        var parent = parent_device(base.as_str())
        let match_index = this.find_device(base.as_str(), parent.as_str())
        if match_index >= 0:
            match this.devices.at(ptr_uint<-match_index):
                Option.some as item:
                    if mount.has_io:
                        if mount.previous_read <= item.value.read_bytes:
                            mount.read_rate = (
                                item.value.read_bytes - mount.previous_read
                            ) / elapsed
                        if mount.previous_write <= item.value.write_bytes:
                            mount.write_rate = (
                                item.value.write_bytes - mount.previous_write
                            ) / elapsed
                    mount.previous_read = item.value.read_bytes
                    mount.previous_write = item.value.write_bytes
                    mount.has_io = true
                Option.none:
                    pass
        base.release()
        parent.release()

    function find_device(base: str, parent: str) -> int:
        var index: ptr_uint = 0
        while index < this.devices.len():
            match this.devices.at(index):
                Option.some as item:
                    if item.value.name.as_str().equal(base):
                        return int<-index
                Option.none:
                    pass
            index += 1
        if parent.len > 0 and not parent.equal(base):
            index = 0
            while index < this.devices.len():
                match this.devices.at(index):
                    Option.some as item:
                        if item.value.name.as_str().equal(parent):
                            return int<-index
                    Option.none:
                        pass
                index += 1
        return -1

    ## Rebuild the physical-drive view after a mount rescan.  Capacity is read
    ## from the mounts, so two partitions of one disk sum naturally while btrfs
    ## subvolumes of the same partition are counted once.
    editable function rebuild_drives() -> void:
        this.release_drives()
        var index: ptr_uint = 0
        while index < this.mounts.len():
            match this.mounts.at(index):
                Option.some as payload:
                    var mount = payload.value
                    this.consider_drive(ref_of(mount))
                Option.none:
                    pass
            index += 1
        index = 0
        while index < this.drives.len():
            let pointer = this.drives.get(index) else:
                return
            var drive = unsafe: read(pointer)
            if drive.total > 0:
                drive.used_percent = (
                    float<-drive.used * 100.0 / float<-drive.total
                )
            else:
                drive.used_percent = 0.0
            unsafe:
                read(pointer) = drive
            index += 1

    editable function consider_drive(mount: ref[Mount]) -> void:
        let device = mount.device.as_str()
        if not device.starts_with("/dev/"):
            return
        if device.starts_with("/dev/mapper/") or device.starts_with("/dev/dm-"):
            return
        var base = string.String.from_str(path.basename(device))
        defer: base.release()
        var name = parent_device(base.as_str())
        defer: name.release()
        if name.len() == 0 or is_virtual_device(name.as_str()):
            return
        var found = this.find_drive(name.as_str())
        if found < 0:
            if this.drives.len() >= ptr_uint<-MAX_DRIVES:
                return
            var probe = this.probe_drive_cached(name.as_str())
            defer: probe.model.release()
            this.drives.push(Drive(
                name = string.String.from_str(name.as_str()),
                model = string.String.from_str(probe.model.as_str()),
                kind = drive_kind(name.as_str(), probe.is_external),
                is_external = probe.is_external,
                total = 0,
                used = 0,
                used_percent = 0.0,
                mount_count = 0,
                partitions = vec.Vec[PartitionUse].create(),
            ))
            found = int<-this.drives.len() - 1
        let pointer = this.drives.get(ptr_uint<-found) else:
            return
        var drive = unsafe: read(pointer)
        drive.mount_count += 1
        add_partition_use(ref_of(drive), device, mount.total, mount.used)
        unsafe:
            read(pointer) = drive

    function find_drive(name: str) -> int:
        var index: ptr_uint = 0
        while index < this.drives.len():
            match this.drives.at(index):
                Option.some as payload:
                    if payload.value.name.as_str().equal(name):
                        return int<-index
                Option.none:
                    pass
            index += 1
        return -1

    ## Model and bus are static, so the udev record is read when a device first
    ## appears, not on every ten-second mount rescan.
    editable function probe_drive_cached(name: str) -> Probe:
        var index: ptr_uint = 0
        while index < this.identities.len():
            match this.identities.at(index):
                Option.some as payload:
                    if payload.value.name.as_str().equal(name):
                        return Probe(
                            model = string.String.from_str(
                                payload.value.model.as_str()
                            ),
                            is_external = payload.value.is_external,
                        )
                Option.none:
                    pass
            index += 1
        var probe = probe_drive(name)
        this.identities.push(DriveIdentity(
            name = string.String.from_str(name),
            model = string.String.from_str(probe.model.as_str()),
            is_external = probe.is_external,
        ))
        return probe


struct Probe:
    model: string.String
    is_external: bool


## The block device's udev record carries the model, bus, and path.  A USB-SATA
## bridge often reports `ID_BUS=ata`; its `ID_PATH` still contains `usb`, which
## is why the path check matters.
function probe_drive(name: str) -> Probe:
    var probe = Probe(model = string.String.create(), is_external = false)
    var base = string.String.create()
    defer: base.release()
    base.assign("/sys/block/")
    base.append(name)
    base.append("/dev")
    match io.read_first_line(base.as_str()):
        Option.some as payload:
            var dev = payload.value
            defer: dev.release()
            var record = string.String.create()
            defer: record.release()
            record.assign("/run/udev/data/b")
            record.append(dev.as_str())
            match io.read_text(record.as_str()):
                Option.some as record_payload:
                    var page = record_payload.value
                    defer: page.release()
                    consume_drive_udev(ref_of(probe), page.as_str())
                Option.none:
                    pass
        Option.none:
            pass
    if probe.model.len() == 0:
        var model = sys_model(name)
        defer: model.release()
        probe.model.assign(model.as_str())
    return probe


function consume_drive_udev(probe: ref[Probe], text: str) -> void:
    var lines = parse.Lines.create(text)
    while true:
        match lines.next():
            Option.none:
                break
            Option.some as payload:
                let line = payload.value
                if line.starts_with("E:ID_MODEL="):
                    if probe.model.len() == 0:
                        probe.model.assign(line[11..line.len])
                else if drive_line_external(line):
                    probe.is_external = true


function sys_model(name: str) -> string.String:
    var model_path = string.String.create()
    defer: model_path.release()
    model_path.assign("/sys/block/")
    model_path.append(name)
    model_path.append("/device/model")
    match io.read_first_line(model_path.as_str()):
        Option.some as payload:
            var model = payload.value
            var trimmed = string.String.from_str(
                model.as_str().trim_ascii_whitespace()
            )
            model.release()
            return trimmed
        Option.none:
            return string.String.create()


function add_partition_use(
    drive: ref[Drive],
    device: str,
    total: ulong,
    used: ulong,
) -> void:
    var index: ptr_uint = 0
    while index < drive.partitions.len():
        match drive.partitions.at(index):
            Option.some as payload:
                if payload.value.device.as_str().equal(device):
                    return
            Option.none:
                pass
        index += 1
    drive.partitions.push(PartitionUse(
        device = string.String.from_str(device),
        total = total,
        used = used,
    ))
    drive.total += total
    drive.used += used


function release_partitions(partitions: ref[vec.Vec[PartitionUse]]) -> void:
    var index: ptr_uint = 0
    while index < partitions.len():
        match partitions.at(index):
            Option.some as payload:
                var part = payload.value
                part.device.release()
            Option.none:
                pass
        index += 1
    partitions.release()


## `ID_BUS=usb` is the direct case; a USB-SATA bridge exposes an ATA disk but
## its `ID_PATH` still names the USB port.
public function drive_line_external(line: str) -> bool:
    if line.starts_with("E:ID_BUS=usb"):
        return true
    if line.starts_with("E:ID_PATH"):
        match parse.find(line, "usb"):
            Option.some:
                return true
            Option.none:
                pass
    return false


public function drive_kind(name: str, is_external: bool) -> DriveKind:
    if name.starts_with("nvme"):
        return DriveKind.nvme
    if is_external:
        return DriveKind.usb
    return DriveKind.sata


public function is_virtual_device(name: str) -> bool:
    if name.starts_with("loop") or name.starts_with("dm-"):
        return true
    if name.starts_with("md") or name.starts_with("zram"):
        return true
    if name.starts_with("ram") or name.starts_with("sr"):
        return true
    return name.starts_with("fd")


## Counters are monotonic in normal operation.  A reset (for example a
## reattached USB drive) is zero traffic, not a wrap-sized spike.
function counter_delta(current: ulong, previous: ulong) -> ulong:
    if current < previous:
        return 0
    return current - previous


## Real filesystems only.  A monitor should show the disks a user can fill, not
## every kernel pseudo-fs.
public function wanted_mount(device: str, mount_point: str, fstype: str) -> bool:
    if mount_point.starts_with("/proc") or mount_point.starts_with("/sys"):
        return false
    if mount_point.starts_with("/dev") and not mount_point.equal("/dev"):
        return false
    if mount_point.starts_with("/run") and not mount_point.starts_with("/run/media"):
        return false
    if fstype.equal("proc") or fstype.equal("sysfs") or fstype.equal("devtmpfs"):
        return false
    if fstype.equal("devpts") or fstype.equal("cgroup") or fstype.equal("cgroup2"):
        return false
    if fstype.equal("securityfs") or fstype.equal("debugfs") or fstype.equal("tracefs"):
        return false
    if fstype.equal("configfs") or fstype.equal("fusectl") or fstype.equal("mqueue"):
        return false
    if fstype.equal("hugetlbfs") or fstype.equal("pstore") or fstype.equal("bpf"):
        return false
    if fstype.equal("autofs") or fstype.equal("binfmt_misc") or fstype.equal("nsfs"):
        return false
    if fstype.equal("efivarfs") or fstype.equal("ramfs"):
        return false
    if fstype.starts_with("fuse.gvfs") or fstype.starts_with("fuse.portal"):
        return false
    if fstype.equal("squashfs") or fstype.equal("erofs"):
        return false
    if device.starts_with("/dev/loop"):
        return false
    if (
        not device.starts_with("/")
        and not device.equal("overlay")
        and not device.starts_with("zfs")
    ):
        return false
    return true


## `/` -> `root`, `/home` -> `home`, `/run/media/me/data` -> `data`.
function mount_label(mount_point: str) -> string.String:
    if mount_point.equal("/"):
        return string.String.from_str("root")
    let base = path.basename(mount_point)
    if base.len == 0:
        return string.String.from_str(mount_point)
    return string.String.from_str(base)


## Partitions report their own I/O on some kernels and only the parent on
## others.  `nvme0n1p2` -> `nvme0n1`; `sda1` -> `sda`.
public function parent_device(name: str) -> string.String:
    if name.len == 0:
        return string.String.create()
    var end = name.len
    while end > 0:
        let value_byte = name.byte_at(end - 1)
        if value_byte < 48 or value_byte > 57:
            break
        end -= 1
    if end == name.len:
        return string.String.from_str(name)

    ## A `p` before the partition digits is the nvme/mmc partition marker.
    var partition_marker = false
    if end > 0 and name.byte_at(end - 1) == 'p':
        if end >= 2:
            let before = name.byte_at(end - 2)
            if before >= 48 and before <= 57:
                end -= 1
                partition_marker = true
    if partition_marker:
        return string.String.from_str(name[0..end])

    ## Device-mapper, md, loop, zram, and nvme namespaces end in a digit but
    ## are whole devices, not partitions.
    let whole = (
        name.starts_with("dm-")
        or name.starts_with("md")
        or name.starts_with("loop")
        or name.starts_with("zram")
        or name.starts_with("nvme")
        or name.starts_with("mmcblk")
    )
    if whole or end == 0:
        return string.String.from_str(name)
    return string.String.from_str(name[0..end])

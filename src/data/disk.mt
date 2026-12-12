## Real filesystems, their capacity, and disk I/O.
##
## The mount list is rebuilt every ten seconds; capacity and I/O rates refresh
## every sample.  Only the devices backing a shown mount contribute to the
## aggregate rate, so partitions and loop devices are not double-counted.

import data.io as io
import data.parse as parse
import history
import std.path as path
import std.string as string
import std.vec as vec
import sys

public const MAX_SHOWN_DISKS: int = 8

const RESCAN_SAMPLES: int = 10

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

public struct DeviceIo:
    name: string.String
    read_bytes: ulong
    write_bytes: ulong

public struct DiskState:
    mounts: vec.Vec[Mount]
    devices: vec.Vec[DeviceIo]
    read_history: history.History
    write_history: history.History
    read_rate: double
    write_rate: double
    sample_count: ptr_uint
    scan_countdown: int


extending DiskState:
    public static function create() -> DiskState:
        return DiskState(
            mounts = vec.Vec[Mount].create(),
            devices = vec.Vec[DeviceIo].create(),
            read_history = history.History.create(),
            write_history = history.History.create(),
            read_rate = 0.0,
            write_rate = 0.0,
            sample_count = 0,
            scan_countdown = 0,
        )

    public editable function release() -> void:
        this.release_mounts()
        this.release_devices()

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

    public editable function refresh(dt: double) -> void:
        let elapsed = if dt > 0.01: dt else: 1.0
        if this.scan_countdown <= 0:
            this.scan_mounts()
            this.scan_countdown = RESCAN_SAMPLES
        this.scan_countdown -= 1

        this.consume_diskstats()
        this.update_mounts(elapsed)
        this.read_history.push(float<-this.read_rate)
        this.write_history.push(float<-this.write_rate)
        this.sample_count += 1

    ## `/proc/self/mounts` is the authoritative list for the current namespace.
    editable function scan_mounts() -> void:
        this.release_mounts()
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
    editable function consume_diskstats() -> void:
        match io.read_text("/proc/diskstats"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                ## Ownership moves into `this.devices`; the linter cannot see it.
                var next = vec.Vec[DeviceIo].create()  # lint: ignore
                var lines = parse.Lines.create(page.as_str())
                while true:
                    match lines.next():
                        Option.none:
                            break
                        Option.some as line:
                            this.consume_disk_line(line.value, ref_of(next))
                this.release_devices()
                this.devices = next

    editable function consume_disk_line(
        line: str,
        new_devices: ref[vec.Vec[DeviceIo]],
    ) -> void:
        var words = parse.Words.create(line)
        let _ = words.next()
        let _ = words.next()
        match words.next():
            Option.none:
                return
            Option.some as name_token:
                var read_sectors: ulong = 0
                var write_sectors: ulong = 0
                var field: int = 0
                while field < 7:
                    match words.next():
                        Option.some as token:
                            if field == 2:
                                read_sectors = parse.parse_ulong(token.value)
                            else if field == 6:
                                write_sectors = parse.parse_ulong(token.value)
                        Option.none:
                            break
                    field += 1
                new_devices.push(DeviceIo(
                    name = string.String.from_str(name_token.value),
                    read_bytes = read_sectors * 512,
                    write_bytes = write_sectors * 512,
                ))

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
                    this.read_rate += mount.read_rate
                    this.write_rate += mount.write_rate
                    let pointer = this.mounts.get(index) else:
                        return
                    unsafe:
                        read(pointer) = mount
                Option.none:
                    pass
            index += 1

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

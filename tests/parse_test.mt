## Pure parser tests.  Every fixture is synthetic so the test does not depend on
## the machine's current process table.

import data.cpu as cpu
import data.disk as disk
import data.mem as mem
import data.net as net
import data.parse as parse
import data.proc as procs
import sys


@[test]
function test_words_and_lines() -> void:
    let text = "cpu  10 20 30\ncpu0 1 2 3 4\n"
    var lines = parse.Lines.create(text)
    match lines.next():
        Option.some as line:
            expect_eq(line.value, "cpu  10 20 30")
        Option.none:
            expect(false)
    match lines.next():
        Option.some as line:
            expect_eq(line.value, "cpu0 1 2 3 4")
        Option.none:
            expect(false)
    expect(lines.next().is_none())

    var words = parse.Words.create("  one\ttwo  three\nfour ")
    expect_eq(words.next().unwrap_or(""), "one")
    expect_eq(words.next().unwrap_or(""), "two")
    expect_eq(words.next().unwrap_or(""), "three")
    expect_eq(words.next().unwrap_or(""), "four")
    expect(words.next().is_none())


@[test]
function test_numbers() -> void:
    expect_eq(parse.parse_ulong("12345"), 12345)
    expect_eq(parse.parse_ulong("abc 42 def"), 42)
    expect_eq(parse.parse_int("-12"), -12)
    expect_eq(parse.parse_int("+7"), 7)
    expect_eq(parse.parse_double("3.5"), 3.5)
    expect_eq(parse.parse_double("-1.25e3"), -1250.0)
    expect_eq(parse.parse_double("2E-2"), 0.02)
    expect_eq(parse.key_value("MemTotal:       16384 kB", "MemTotal:"), 16384)


@[test]
function test_find_and_rfind() -> void:
    let text = "cpu  1 2 3"
    expect_eq(parse.find(text, "2 3"), Option[ptr_uint].some(value = 7))
    expect(parse.find(text, "zzz").is_none())
    expect_eq(parse.rfind_byte("123) 456) 789", ')'), Option[ptr_uint].some(value = 8))
    expect_eq(
        parse.rfind_byte("(name with (parens)) S 1 2", ')'),
        Option[ptr_uint].some(value = 19),
    )


@[test]
function test_unescape_mount() -> void:
    var value = parse.unescape_mount("/run/media/me/My\\040Disk")
    defer: value.release()
    expect_eq(value.as_str(), "/run/media/me/My Disk")


@[test]
function test_cpu_times() -> void:
    let times = cpu.parse_times("cpu  100 20 30 40 5 6 7 8 9 10")
    expect_eq(times.user, 100)
    expect_eq(times.nice, 20)
    expect_eq(times.system, 30)
    expect_eq(times.idle, 40)
    expect_eq(times.iowait, 5)
    expect_eq(times.irq, 6)
    expect_eq(times.softirq, 7)
    expect_eq(times.steal, 8)
    expect_eq(times.total(), ulong<-(100 + 20 + 30 + 40 + 5 + 6 + 7 + 8))
    expect_eq(times.idle_total(), 45)
    expect_eq(cpu.core_index("cpu12"), 12)
    expect_eq(cpu.core_index("cpu"), -1)


@[test]
function test_proc_stat_with_spaces() -> void:
    ## comm may contain both spaces and a closing parenthesis.
    let fixture = (
        "123 (web (renderer) worker) S 1 123 123 0 -1 4194560 100 0 0 0"
        + " 11 22 0 0 20 0 7 0 999 100000 50 18446744073709551615"
    )
    match procs.parse_proc_stat(fixture):
        Option.some as parsed:
            let stat = parsed.value
            expect_eq(stat.state, 'S')
            expect_eq(stat.ppid, 1)
            expect_eq(stat.cpu_ticks, 33)
            expect_eq(stat.nice, 0)
            expect_eq(stat.threads, 7)
            expect_eq(stat.start_ticks, 999)
            expect_eq(stat.rss_pages, 50)
        Option.none:
            expect(false)
    expect(procs.parse_proc_stat("not a stat line").is_none())


@[test]
function test_parent_device() -> void:
    var value = disk.parent_device("nvme0n1p2")
    defer: value.release()
    expect_eq(value.as_str(), "nvme0n1")

    var second = disk.parent_device("sda1")
    defer: second.release()
    expect_eq(second.as_str(), "sda")

    var whole = disk.parent_device("nvme0n1")
    defer: whole.release()
    expect_eq(whole.as_str(), "nvme0n1")


@[test]
function test_drive_classification() -> void:
    expect(disk.drive_kind("nvme0n1", false) == disk.DriveKind.nvme)
    expect(disk.drive_kind("sda", false) == disk.DriveKind.sata)
    expect(disk.drive_kind("sdb", true) == disk.DriveKind.usb)
    expect(disk.drive_line_external("E:ID_BUS=usb"))
    expect(disk.drive_line_external(
        "E:ID_PATH=pci-0000:00:14.0-usb-0:9.2:1.0-scsi-0:0:0:0"
    ))
    expect(not disk.drive_line_external("E:ID_BUS=ata"))
    expect(not disk.drive_line_external(
        "E:ID_PATH=pci-0000:06:00.0-nvme-1"
    ))
    expect(disk.is_virtual_device("loop0"))
    expect(disk.is_virtual_device("dm-0"))
    expect(disk.is_virtual_device("md127"))
    expect(disk.is_virtual_device("zram0"))
    expect(not disk.is_virtual_device("sda"))
    expect(not disk.is_virtual_device("nvme0n1"))


@[test]
function test_mount_filter() -> void:
    expect(disk.wanted_mount("/dev/nvme0n1p2", "/", "ext4"))
    expect(disk.wanted_mount("/dev/sda1", "/home", "btrfs"))
    expect(not disk.wanted_mount("proc", "/proc", "proc"))
    expect(not disk.wanted_mount("tmpfs", "/run", "tmpfs"))
    expect(not disk.wanted_mount("/dev/loop0", "/snap/core", "squashfs"))
    expect(not disk.wanted_mount("sysfs", "/sys", "sysfs"))


@[test]
function test_contains_text() -> void:
    expect(procs.contains_text("Firefox", "fire"))
    expect(procs.contains_text("/usr/bin/konsole", "KONSOLE"))
    expect(not procs.contains_text("bash", "zsh"))
    expect(procs.contains_text("anything", ""))


@[test]
function test_diskstat_fields() -> void:
    let line = (
        "259 0 nvme0n1 100 2 800 10 50 3 400 20 4 30 40"
        + " 0 0 0 0 0 0"
    )
    var state = disk.DiskState.create()
    defer: state.release()
    let expected_read: ulong = 800 * 512
    let expected_write: ulong = 400 * 512
    match state.parse_diskstat_line(line):
        Option.some as parsed:
            var device = parsed.value
            defer: device.name.release()
            expect_eq(device.name.as_str(), "nvme0n1")
            expect_eq(device.read_ops, 100)
            expect_eq(device.write_ops, 50)
            expect_eq(device.read_bytes, expected_read)
            expect_eq(device.write_bytes, expected_write)
            expect_eq(device.in_flight, 4)
            expect_eq(device.io_ticks_ms, 30)
            expect_eq(device.weighted_ms, 40)
        Option.none:
            expect(false)


@[test]
function test_disk_activity_deltas() -> void:
    var state = disk.DiskState.create()
    defer: state.release()
    state.consume_diskstats_text(
        "259 0 nvme1n1 100 0 800 5 50 0 400 10 4 80 90\n",
        1.0,
    )
    let first = state.activity_for("nvme1n1")
    expect(not first.valid)
    expect_eq(first.read_iops, 0.0)
    expect_eq(first.in_flight, 4)

    state.consume_diskstats_text(
        "259 0 nvme1n1 160 0 1600 25 70 0 600 30 2 180 250\n",
        2.0,
    )
    let second = state.activity_for("nvme1n1")
    expect(second.valid)
    expect(second.read_iops > 29.9 and second.read_iops < 30.1)
    expect(second.write_iops > 9.9 and second.write_iops < 10.1)
    expect(second.read_rate > 204799.0 and second.read_rate < 204801.0)
    expect(second.write_rate > 51199.0 and second.write_rate < 51201.0)
    expect(second.busy_percent > 4.9 and second.busy_percent < 5.1)
    expect(second.await_ms > 1.9 and second.await_ms < 2.1)
    expect_eq(second.in_flight, 2)


@[test]
function test_mem_activity() -> void:
    var state = mem.MemState.create()
    defer: state.release()
    state.consume(
        "MemTotal: 1024 kB\nMemFree: 256 kB\nMemAvailable: 512 kB\n"
        + "Cached: 128 kB\nSwapTotal: 2048 kB\nSwapFree: 1024 kB\n"
        + "Dirty: 1024 kB\nWriteback: 2048 kB\n",
    )
    let expected_dirty: ulong = 1024 * 1024
    let expected_writeback: ulong = 2048 * 1024
    expect_eq(state.dirty, expected_dirty)
    expect_eq(state.writeback, expected_writeback)
    state.consume_activity(
        "pswpin 100\npswpout 200\npgpgin 1000\npgpgout 2000\n"
        + "pgscan_direct 50\npgscan_kswapd 60\n",
        1.0,
    )
    expect(state.activity_ready)
    expect_eq(state.swap_in_rate, 0.0)
    state.consume_activity(
        "pswpin 200\npswpout 400\npgpgin 3000\npgpgout 6000\n"
        + "pgscan_direct 100\npgscan_kswapd 120\n",
        2.0,
    )
    let page_bytes = double<-sys.page_size()
    let expected_in = 100.0 * page_bytes / 2.0
    let expected_out = 200.0 * page_bytes / 2.0
    expect(
        state.swap_in_rate > expected_in - 1.0
        and state.swap_in_rate < expected_in + 1.0,
    )
    expect(
        state.swap_out_rate > expected_out - 1.0
        and state.swap_out_rate < expected_out + 1.0,
    )
    expect(state.page_in_rate > 999.9 and state.page_in_rate < 1000.1)
    expect(state.page_out_rate > 1999.9 and state.page_out_rate < 2000.1)
    expect(state.reclaim_rate > 54.9 and state.reclaim_rate < 55.1)


@[test]
function test_net_packets_and_errors() -> void:
    var state = net.NetState.create()
    defer: state.release()
    state.consume(
        "\n\neth0: 1000 10 1 2 0 0 0 0 2000 20 3 4 0 0 0 0\n",
        1.0,
    )
    var iface = state.interfaces.at(0).unwrap()
    expect_eq(iface.rx_packets, 10)
    expect_eq(iface.tx_packets, 20)
    expect_eq(iface.rx_errors, 1)
    expect_eq(iface.tx_errors, 3)
    expect_eq(iface.rx_dropped, 2)
    expect_eq(iface.tx_dropped, 4)
    expect_eq(iface.rx_pps, 0.0)
    expect_eq(iface.rx_error_delta, 0)

    state.consume(
        "\n\neth0: 3000 40 2 5 0 0 0 0 5000 60 3 9 0 0 0 0\n",
        2.0,
    )
    iface = state.interfaces.at(0).unwrap()
    expect(iface.rx_rate > 999.9 and iface.rx_rate < 1000.1)
    expect(iface.tx_rate > 1499.9 and iface.tx_rate < 1500.1)
    expect(iface.rx_pps > 14.9 and iface.rx_pps < 15.1)
    expect(iface.tx_pps > 19.9 and iface.tx_pps < 20.1)
    expect_eq(iface.rx_error_delta, 1)
    expect_eq(iface.tx_error_delta, 0)
    expect_eq(iface.rx_drop_delta, 3)
    expect_eq(iface.tx_drop_delta, 5)

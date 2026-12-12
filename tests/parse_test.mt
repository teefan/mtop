## Pure parser tests.  Every fixture is synthetic so the test does not depend on
## the machine's current process table.

import data.cpu as cpu
import data.disk as disk
import data.parse as parse
import data.proc as procs
import std.string as string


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

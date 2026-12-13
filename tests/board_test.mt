## Pure math behind the 3D mainboard pulses and camera framing.

import std.raylib as rl
import ui.board as board


@[test]
function test_rate_level() -> void:
    expect_eq(board.rate_level(0.0), 0.0)
    expect(board.rate_level(1024.0) > 0.2)
    expect(board.rate_level(1024.0 * 1024.0) > 0.6)
    expect(board.rate_level(100.0 * 1024.0 * 1024.0) > 0.95)
    expect(board.rate_level(1.0e18) <= 1.0)


@[test]
function test_point_on_path() -> void:
    let path: array[rl.Vector3, 3] = (
        rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
        rl.Vector3(x = 2.0, y = 0.0, z = 0.0),
        rl.Vector3(x = 2.0, y = 0.0, z = 2.0),
    )
    let start = board.point_on_path(path.as_span(), 0.0)
    expect_eq(start.x, 0.0)
    expect_eq(start.z, 0.0)
    let corner = board.point_on_path(path.as_span(), 0.5)
    expect_eq(corner.x, 2.0)
    expect_eq(corner.z, 0.0)
    let middle = board.point_on_path(path.as_span(), 0.75)
    expect_eq(middle.x, 2.0)
    expect_eq(middle.z, 1.0)
    let finish = board.point_on_path(path.as_span(), 1.0)
    expect_eq(finish.x, 2.0)
    expect_eq(finish.z, 2.0)


@[test]
function test_gpu_lanes_and_power() -> void:
    expect_eq(board.gpu_lane_fill(0.0), 0.0)
    expect_eq(board.gpu_lane_fill(50.0), 16.0)
    expect_eq(board.gpu_lane_fill(100.0), 32.0)
    expect_eq(board.gpu_lane_fill(-5.0), 0.0)
    expect_eq(board.gpu_lane_fill(150.0), 32.0)
    expect_eq(board.power_segments(-1.0, 180.0), 0)
    expect_eq(board.power_segments(30.0, 180.0), 1)
    expect_eq(board.power_segments(100.0, 180.0), 3)
    expect_eq(board.power_segments(180.0, 180.0), 4)
    expect_eq(board.power_segments(200.0, 180.0), 4)
    expect_eq(board.power_segments(50.0, 0.0), 0)


@[test]
function test_chip_fill() -> void:
    expect_eq(board.chip_fill(0.0, 0, 8), 0.0)
    expect_eq(board.chip_fill(1.0, 7, 8), 1.0)
    let partial = board.chip_fill(0.36, 2, 8)
    expect(partial > 0.87 and partial < 0.89)
    expect_eq(board.chip_fill(0.36, 3, 8), 0.0)
    expect_eq(board.chip_fill(0.5, 3, 8), 1.0)
    expect_eq(board.chip_fill(0.5, 4, 8), 0.0)
    expect_eq(board.chip_fill(0.5, -1, 8), 0.0)
    expect_eq(board.chip_fill(0.5, 8, 8), 0.0)


@[test]
function test_vram_fraction() -> void:
    expect_eq(board.vram_fraction(0, 0), 0.0)
    expect_eq(board.vram_fraction(0, 100), 0.0)
    let quarter = board.vram_fraction(25, 100)
    expect(quarter > 0.249 and quarter < 0.251)
    expect_eq(board.vram_fraction(100, 100), 1.0)
    expect_eq(board.vram_fraction(200, 100), 1.0)


@[test]
function test_dimm_chip_offsets() -> void:
    ## Packages are centered on the 5.36-long module: the first and last leave
    ## the same 0.085 margin at each end.
    let first = board.dimm_chip_offset(0, 8)
    let last = board.dimm_chip_offset(7, 8)
    expect(first > 2.34 and first < 2.35)
    expect(last > -2.35 and last < -2.34)
    expect_eq(first + last, 0.0)
    expect(first + 0.25 < 2.68)
    expect(last - 0.25 > -2.68)
    let lower_middle = board.dimm_chip_offset(3, 8)
    let upper_middle = board.dimm_chip_offset(4, 8)
    expect(lower_middle > 0.33 and lower_middle < 0.34)
    expect_eq(lower_middle + upper_middle, 0.0)
    expect_eq(board.dimm_chip_offset(-1, 8), 0.0)
    expect_eq(board.dimm_chip_offset(8, 8), 0.0)
    expect_eq(board.dimm_chip_offset(0, 0), 0.0)


@[test]
function test_trace_paths_are_orthogonal() -> void:
    let net_link = board.net_path()
    expect(board.path_is_orthogonal(net_link.as_span()))
    let net = board.net_packet_path()
    expect(board.path_is_orthogonal(net.as_span()))
    let disk = board.disk_path()
    expect(board.path_is_orthogonal(disk.as_span()))
    let swap = board.swap_path()
    expect(board.path_is_orthogonal(swap.as_span()))
    let diagonal: array[rl.Vector3, 2] = (
        rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
        rl.Vector3(x = 1.0, y = 0.0, z = 1.0),
    )
    expect(not board.path_is_orthogonal(diagonal.as_span()))


@[test]
function test_signal_bars() -> void:
    expect_eq(board.signal_bars(0), 0)
    expect_eq(board.signal_bars(-40), 5)
    expect_eq(board.signal_bars(-55), 4)
    expect_eq(board.signal_bars(-65), 3)
    expect_eq(board.signal_bars(-75), 2)
    expect_eq(board.signal_bars(-90), 1)


@[test]
function test_packet_levels() -> void:
    expect_eq(board.packet_level(0.0), 0.0)
    expect(board.packet_level(100.0) > 0.4)
    expect(board.packet_level(10000.0) > 0.85)
    expect(board.packet_level(1.0e9) <= 1.0)


@[test]
function test_disk_activity_levels() -> void:
    expect_eq(board.activity_level(0.0), 0.0)
    expect(board.activity_level(100.0) > 0.49)
    expect(board.activity_level(10000.0) > 0.99)
    expect_eq(board.queue_level(0), 0.0)
    let half = board.queue_level(4)
    expect(half > 0.49 and half < 0.51)
    expect_eq(board.queue_level(99), 1.0)
    expect_eq(board.latency_level(1.0), 0.0)
    expect_eq(board.latency_level(100.0), 1.0)
    let mid = board.latency_level(26.0)
    expect(mid > 0.49 and mid < 0.51)


@[test]
function test_pulse_sizes() -> void:
    expect_eq(board.pulse_size(0.0), 1.0)
    let small = board.pulse_size(64.0)
    let medium = board.pulse_size(1500.0)
    let large = board.pulse_size(1048576.0)
    expect(small >= 0.7 and small < medium)
    expect(medium > 1.0 and medium < large)
    expect(large <= 1.6)

## NVIDIA telemetry parsing, including the fields a card may not report.

import data.gpu as gpu


@[test]
function test_nvidia_telemetry() -> void:
    var state = gpu.GpuState.create()
    defer: state.release()
    let line = (
        "NVIDIA GeForce RTX 2080 Ti, 4, 5, 576, 11264, 54.38, 300, "
        + "405, 35.60, 180.00, 35, 0, 0"
    )
    expect(gpu.parse_nvidia_line(ref_of(state), line))
    expect_eq(state.name.as_str(), "NVIDIA GeForce RTX 2080 Ti")
    expect(state.utilization > 3.9 and state.utilization < 4.1)
    expect(state.mem_utilization > 4.9 and state.mem_utilization < 5.1)
    let expected_used: ulong = 576 * 1024 * 1024
    let expected_total: ulong = 11811160064
    expect_eq(state.mem_used, expected_used)
    expect_eq(state.mem_total, expected_total)
    expect(state.temp_c > 54.3 and state.temp_c < 54.5)
    expect_eq(state.sm_clock_mhz, 300)
    expect_eq(state.mem_clock_mhz, 405)
    expect(state.power_w > 35.5 and state.power_w < 35.7)
    expect(state.power_limit_w > 179.9 and state.power_limit_w < 180.1)
    expect_eq(state.fan_percent, 35.0)
    expect_eq(state.encoder, 0.0)
    expect_eq(state.decoder, 0.0)
    expect(state.valid)


@[test]
function test_nvidia_missing_fields() -> void:
    var state = gpu.GpuState.create()
    defer: state.release()
    let line = (
        "Laptop GPU, 12, [N/A], 512, 8192, [N/A], [N/A], [N/A], "
        + "[N/A], [N/A], [N/A], [N/A], [N/A]"
    )
    expect(gpu.parse_nvidia_line(ref_of(state), line))
    expect_eq(state.mem_utilization, -1.0)
    expect_eq(state.temp_c, -1000.0)
    expect_eq(state.sm_clock_mhz, 0)
    expect_eq(state.mem_clock_mhz, 0)
    expect_eq(state.power_w, -1.0)
    expect_eq(state.power_limit_w, 0.0)
    expect_eq(state.fan_percent, -1.0)
    expect_eq(state.encoder, -1.0)
    expect_eq(state.decoder, -1.0)
    expect(not gpu.parse_nvidia_line(ref_of(state), "GPU, 1, 2"))

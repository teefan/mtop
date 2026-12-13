## Sensor label/index rules and default sentinels.

import data.sensors as sensors


@[test]
function test_core_labels() -> void:
    expect_eq(sensors.parse_core_label("Core 0"), 0)
    expect_eq(sensors.parse_core_label("Core 7"), 7)
    expect_eq(sensors.parse_core_label("Package id 0"), -1)
    expect_eq(sensors.parse_core_label("Tctl"), -1)
    expect_eq(sensors.parse_core_label("Core"), -1)


@[test]
function test_nvme_index() -> void:
    expect_eq(sensors.parse_nvme_index("nvme0"), 0)
    expect_eq(sensors.parse_nvme_index("nvme1n1"), 1)
    expect_eq(
        sensors.parse_nvme_index(
            "/sys/devices/pci0000:00/0000:00:1d.0/nvme/nvme0"
        ),
        0,
    )
    expect_eq(
        sensors.parse_nvme_index(
            "/sys/devices/pci0000:00/0000:00:1b.4/nvme/nvme12"
        ),
        12,
    )
    expect_eq(sensors.parse_nvme_index("sda"), -1)


@[test]
function test_pcie_parsing() -> void:
    expect_eq(sensors.parse_pcie_gen("2.5 GT/s PCIe"), 1)
    expect_eq(sensors.parse_pcie_gen("5.0 GT/s PCIe"), 2)
    expect_eq(sensors.parse_pcie_gen("8.0 GT/s PCIe"), 3)
    expect_eq(sensors.parse_pcie_gen("16.0 GT/s PCIe"), 4)
    expect_eq(sensors.parse_pcie_width("x4"), 4)
    expect_eq(sensors.parse_pcie_width("x16"), 16)
    expect_eq(sensors.parse_pcie_width("unknown"), 0)


@[test]
function test_temperature_level() -> void:
    expect_eq(sensors.temperature_level(-1000.0), 0.0)
    expect_eq(sensors.temperature_level(30.0), 0.0)
    expect_eq(sensors.temperature_level(90.0), 1.0)
    let mid = sensors.temperature_level(62.5)
    expect(mid > 0.49 and mid < 0.51)


@[test]
function test_live_discovery() -> void:
    var state = sensors.Sensors.create()
    defer: state.release()
    state.refresh()
    expect(state.ready)
    if state.core_count > 0:
        expect(state.hottest_core() > -100.0 and state.hottest_core() < 200.0)
        if state.logical_count > 0:
            expect(
                state.logical_core_temp(0) > -100.0
                and state.logical_core_temp(0) < 200.0,
            )
    if state.package_path.len() > 0:
        expect(state.package_c > -100.0 and state.package_c < 200.0)
    if state.dimm_count > 0:
        expect(state.dimm_max() > -100.0 and state.dimm_max() < 200.0)
    if state.nvme_count > 0:
        # A discovered controller can expose hwmon without a readable
        # composite temp; that reports the -1000 sentinel, not a value.
        let temp = state.nvme_c[0]
        expect(temp == -1000.0 or (temp > -100.0 and temp < 200.0))


@[test]
function test_default_sentinels() -> void:
    var state = sensors.Sensors.create()
    defer: state.release()
    expect(not state.ready)
    expect_eq(state.logical_core_temp(0), -1000.0)
    expect_eq(state.dimm_temp(0), -1000.0)
    expect_eq(state.nvme_temp("nvme0n1"), -1000.0)
    expect_eq(state.hottest_core(), -1000.0)
    expect_eq(state.hottest_package(), -1000.0)

## DIMM inventory parsing from the world-readable udev DMI record.

import data.dimm as dimm

const SAMPLE: str = (
    "E:MEMORY_DEVICE_0_SIZE=8589934592\n"
    + "E:MEMORY_DEVICE_0_LOCATOR=DIMM_A1\n"
    + "E:MEMORY_DEVICE_0_TYPE=DDR4\n"
    + "E:MEMORY_DEVICE_0_SPEED_MTS=3200\n"
    + "E:MEMORY_DEVICE_1_SIZE=0\n"
    + "E:MEMORY_DEVICE_1_LOCATOR=DIMM_A2\n"
    + "E:MEMORY_DEVICE_1_TYPE=Unknown\n"
    + "E:MEMORY_DEVICE_1_SPEED_MTS=0\n"
    + "E:MEMORY_DEVICE_2_SIZE=8589934592\n"
    + "E:MEMORY_DEVICE_2_LOCATOR=DIMM_B1\n"
    + "E:MEMORY_DEVICE_2_TYPE=DDR4\n"
    + "E:MEMORY_DEVICE_2_SPEED_MTS=3200\n"
    + "E:MEMORY_DEVICE_3_SIZE=0\n"
    + "E:MEMORY_DEVICE_3_LOCATOR=DIMM_B2\n"
    + "E:MEMORY_DEVICE_3_TYPE=Unknown\n"
    + "E:MEMORY_DEVICE_3_SPEED_MTS=0\n"
    + "E:MEMORY_ARRAY_NUM_DEVICES=4\n"
)


@[test]
function test_mixed_slots() -> void:
    var inventory = dimm.Inventory.create()
    defer: inventory.release()
    inventory.consume_udev(SAMPLE)
    expect(inventory.known)
    expect_eq(inventory.slots, 4)
    expect_eq(inventory.dimms.len(), 4)
    expect_eq(inventory.populated_count(), 2)
    let expected_module: ulong = 8589934592
    match inventory.dimms.at(0):
        Option.some as payload:
            let dim = payload.value
            expect_eq(dim.size, expected_module)
            expect_eq(dim.locator.as_str(), "DIMM_A1")
            expect_eq(dim.kind.as_str(), "DDR4")
            expect_eq(dim.speed_mts, 3200)
        Option.none:
            expect(false)
    match inventory.dimms.at(1):
        Option.some as payload:
            let dim = payload.value
            expect_eq(dim.size, 0)
            expect_eq(dim.locator.as_str(), "DIMM_A2")
        Option.none:
            expect(false)
    match inventory.dimms.at(2):
        Option.some as payload:
            expect_eq(payload.value.locator.as_str(), "DIMM_B1")
        Option.none:
            expect(false)


@[test]
function test_device_count_fallback() -> void:
    var inventory = dimm.Inventory.create()
    defer: inventory.release()
    inventory.consume_udev(
        "E:MEMORY_DEVICE_0_SIZE=17179869184\n"
        + "E:MEMORY_DEVICE_0_LOCATOR=ChannelA-DIMM1\n"
        + "E:MEMORY_DEVICE_0_TYPE=DDR4\n",
    )
    expect(inventory.known)
    expect_eq(inventory.slots, 1)
    expect_eq(inventory.populated_count(), 1)


@[test]
function test_unrelated_udev_record() -> void:
    var inventory = dimm.Inventory.create()
    defer: inventory.release()
    inventory.consume_udev(
        "E:ID_BUS=usb\nE:ID_MODEL=Expansion\nE:ID_PATH=pci-0000:00:14.0-usb-0:9\n"
    )
    expect(not inventory.known)
    expect_eq(inventory.slots, 0)
    expect_eq(inventory.dimms.len(), 0)

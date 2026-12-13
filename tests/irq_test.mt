## Device interrupt classification and per-core deltas.

import data.irq as irq


@[test]
function test_irq_deltas() -> void:
    var state = irq.IrqState.create()
    defer: state.release()
    state.consume(
        "           CPU0       CPU1\n"
        + " 17: 10 0 IR-IO-APIC 17-fasteoi snd_hda_intel:card0\n"
        + "171: 0 20 IR-PCI-MSI-0000:00:1f.6 0-edge eno1\n"
        + "172: 5 0 IR-PCI-MSIX-0000:05:00.0 0-edge iwlwifi:default_queue\n"
        + "999: 1 1 IR-IO-APIC 2-edge timer\n",
    )
    expect(state.ready)
    expect_eq(state.core_count, 2)
    expect_eq(state.delta_for(irq.IrqKind.audio), 0)
    expect_eq(state.core_delta(0), 0)

    state.consume(
        "           CPU0       CPU1\n"
        + " 17: 15 0 IR-IO-APIC 17-fasteoi snd_hda_intel:card0\n"
        + "171: 0 30 IR-PCI-MSI-0000:00:1f.6 0-edge eno1\n"
        + "172: 7 0 IR-PCI-MSIX-0000:05:00.0 0-edge iwlwifi:default_queue\n"
        + "999: 5 5 IR-IO-APIC 2-edge timer\n",
    )
    expect_eq(state.delta_for(irq.IrqKind.audio), 5)
    expect_eq(state.delta_for(irq.IrqKind.wifi), 2)
    expect_eq(state.delta_for(irq.IrqKind.net), 10)
    expect_eq(state.core_delta(0), 7)
    expect_eq(state.core_delta(1), 10)
    expect_eq(state.core_delta(2), 0)

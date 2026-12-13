## Wi-Fi link-quality parsing.

import data.wireless as wireless


@[test]
function test_wireless_line() -> void:
    var state = wireless.WirelessState.create()
    defer: state.release()
    state.consume(
        "Inter-| sta-| Quality | Discarded packets | Missed | WE\n"
        + " face | tus | link level noise | nwid crypt frag retry misc |"
        + " beacon | 22\n"
        + "wlp5s0: 0000 70. -36. -256 0 0 0 0 28239 0\n",
    )
    expect(state.present)
    expect_eq(state.name.as_str(), "wlp5s0")
    expect_eq(state.quality, 70)
    expect_eq(state.level_dbm, -36)
    expect_eq(state.noise_dbm, -256)
    state.consume("face | no interface\n")
    expect(not state.present)

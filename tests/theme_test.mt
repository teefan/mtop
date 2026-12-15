## Theme colors and btop `.theme` import.

import std.fs as fs
import std.string as string
import ui.theme as theme


@[test]
function test_hex_colors() -> void:
    match theme.parse_color("#ff0000"):
        Option.some as value:
            expect_eq(value.value.r, 255)
            expect_eq(value.value.g, 0)
            expect_eq(value.value.b, 0)
            expect_eq(value.value.a, 255)
        Option.none:
            expect(false)
    match theme.parse_color("#0f0"):
        Option.some as value:
            expect_eq(value.value.r, 0)
            expect_eq(value.value.g, 255)
            expect_eq(value.value.b, 0)
        Option.none:
            expect(false)
    match theme.parse_color("#10203080"):
        Option.some as value:
            expect_eq(value.value.r, 16)
            expect_eq(value.value.g, 32)
            expect_eq(value.value.b, 48)
            expect_eq(value.value.a, 128)
        Option.none:
            expect(false)


@[test]
function test_rgb_colors() -> void:
    match theme.parse_color("12 34 56"):
        Option.some as value:
            expect_eq(value.value.r, 12)
            expect_eq(value.value.g, 34)
            expect_eq(value.value.b, 56)
        Option.none:
            expect(false)
    expect(theme.parse_color("not a color").is_none())
    expect(theme.parse_color("#zzzzzz").is_none())


@[test]
function test_default_theme() -> void:
    let palette = theme.default_theme()
    expect_eq(palette.accent.r, 126)
    expect_eq(palette.accent.g, 217)
    expect_eq(palette.accent.b, 160)


@[test]
function test_btop_theme() -> void:
    var file = string.String.create()
    defer: file.release()
    match fs.create_temporary_file_in_system_temp("toptea-theme-", ".theme"):
        Result.success as payload:
            file = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "theme fixture create failed")
            return
    let body = (
        "theme[main_bg]=\"#101820\"\n"
        + "theme[main_fg]=\"#eeeeee\"\n"
        + "theme[title]=\"#112233\"\n"
        + "theme[cpu_box]=\"#445566\"\n"
        + "theme[used_start]=\"#aa0000\"\n"
        + "not_a_theme_line\n"
    )
    match fs.write_text(file.as_str(), body):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            expect(false, "theme fixture write failed")

    var palette = theme.default_theme()
    theme.load_theme_file(ref_of(palette), file.as_str())
    expect_eq(palette.bg.r, 16)
    expect_eq(palette.bg.g, 24)
    expect_eq(palette.bg.b, 32)
    expect_eq(palette.text.r, 238)
    expect_eq(palette.cpu_accent.r, 68)
    expect_eq(palette.mem_used.r, 170)
    let _ = fs.remove(file.as_str())


@[test]
function test_mix_heat() -> void:
    let palette = theme.default_theme()
    let blended = theme.mix(palette.cpu_lo, palette.cpu_hi, 0.5)
    expect(blended.r > palette.cpu_lo.r or blended.r < palette.cpu_hi.r)
    let hot = theme.heat(palette, 100.0)
    expect_eq(hot.r, palette.cpu_hi.r)
    expect_eq(hot.g, palette.cpu_hi.g)
    expect_eq(hot.b, palette.cpu_hi.b)

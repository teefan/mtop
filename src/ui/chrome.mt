## Window chrome: the identity header, the status footer, and the help overlay.

import data.sample as sample
import format
import std.raylib as rl
import std.string as string
import std.time as time
import ui.draw as draw
import ui.font as font
import ui.layout as layout
import ui.theme as theme
import view


public function header(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
) -> void:
    font.draw(font.TextSize.lg, "MTOP", bounds.x, bounds.y + 4.0, palette.accent)
    font.draw(
        font.TextSize.xs,
        "SYSTEM MONITOR",
        bounds.x + 72.0,
        bounds.y + 12.0,
        palette.dim,
    )

    ## Right side: optional sensors, then the clock.
    var clock_buffer: str_buffer[32]
    current_clock(ref_of(clock_buffer))
    var right = bounds.x + bounds.width
    let clock_width = font.measure(font.TextSize.lg, clock_buffer.as_str()) + 8.0
    font.draw(
        font.TextSize.lg,
        clock_buffer.as_str(),
        right - clock_width,
        bounds.y + 6.0,
        palette.text,
    )
    right -= clock_width + 18.0

    if snapshot.battery.present and snapshot.battery.percent >= 0.0:
        var battery_buffer: str_buffer[16]
        format.format_percent(ref_of(battery_buffer), snapshot.battery.percent, 0)
        var battery_value: str_buffer[64]
        battery_value.assign(battery_buffer.as_str())
        if snapshot.battery.status.as_str().equal("Charging"):
            battery_value.append("  CHG")
        else if snapshot.battery.status.as_str().equal("Full"):
            battery_value.append("  FULL")
        else if snapshot.battery.seconds_left > 0:
            var remaining: str_buffer[24]
            format.format_duration(
                ref_of(remaining), snapshot.battery.seconds_left
            )
            battery_value.append("  ")
            battery_value.append(remaining.as_str())
        let battery_width = 150.0
        draw.pill(
            palette,
            right - battery_width,
            bounds.y + 7.0,
            battery_width,
            if snapshot.battery.percent < 20.0: palette.bad else: palette.good,
            "POWER",
            battery_value.as_str(),
        )
        right -= battery_width + 8.0

    if snapshot.gpu.valid:
        var gpu_buffer: str_buffer[48]
        var temperature: str_buffer[16]
        format.format_temperature(ref_of(temperature), snapshot.gpu.temp_c)
        gpu_buffer.assign_format(
            f"GPU #{snapshot.gpu.utilization:.0}%  #{temperature.as_str()}"
        )
        let gpu_width = 142.0
        draw.pill(
            palette,
            right - gpu_width,
            bounds.y + 7.0,
            gpu_width,
            palette.proc_accent,
            "GPU",
            gpu_buffer.as_str(),
        )
        right -= gpu_width + 8.0

    var temp_buffer: str_buffer[24]
    format.format_temperature(ref_of(temp_buffer), snapshot.cpu.temp_c)
    var load_buffer: str_buffer[24]
    load_buffer.assign_format(f"L #{snapshot.system.load1:.2}")
    let cpu_width = 108.0
    draw.pill(
        palette,
        right - cpu_width,
        bounds.y + 7.0,
        cpu_width,
        palette.warn,
        "CPU",
        temp_buffer.as_str(),
    )
    right -= cpu_width + 8.0
    let load_width = 116.0
    draw.pill(
        palette,
        right - load_width,
        bounds.y + 7.0,
        load_width,
        palette.accent2,
        "LOAD",
        load_buffer.as_str(),
    )

    ## Host identity fills the gap between the mark and the pill block.  The
    ## fitted draw keeps a long hostname from running under the pills at 1100.
    var identity_buffer: str_buffer[192]
    identity_buffer.assign(snapshot.system.hostname.as_str())
    if bounds.width >= 1300.0:
        identity_buffer.append("  ·  ")
        identity_buffer.append(snapshot.system.os_name.as_str())
        identity_buffer.append("  ·  ")
        identity_buffer.append(snapshot.system.kernel.as_str())
    let identity_width = right - load_width - (bounds.x + 210.0) - 12.0
    draw.text_fitted(
        font.TextSize.sm,
        identity_buffer.as_str(),
        bounds.x + 210.0,
        bounds.y + 10.0,
        identity_width,
        palette.muted,
    )


public function footer(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
    state: ref[view.State],
    fps: int,
    now: double,
    theme_name: str,
    sample_interval_ms: int,
) -> void:
    var x = bounds.x
    var interval_buffer: str_buffer[16]
    interval_buffer.assign_format(f"#{sample_interval_ms} ms")
    x += draw.keycap(palette, x, bounds.y, "SAMPLE")
    font.draw(
        font.TextSize.xs,
        interval_buffer.as_str(),
        x + 4.0,
        bounds.y + 2.0,
        palette.muted,
    )
    x += font.measure(font.TextSize.xs, interval_buffer.as_str()) + 18.0

    var sample_buffer: str_buffer[32]
    sample_buffer.assign_format(f"#{snapshot.sample_ms:.1} ms")
    font.draw(font.TextSize.xs, "COLLECT", x, bounds.y + 2.0, palette.dim)
    font.draw(
        font.TextSize.xs,
        sample_buffer.as_str(),
        x + 58.0,
        bounds.y + 2.0,
        palette.muted,
    )
    x += 128.0

    var fps_buffer: str_buffer[16]
    fps_buffer.assign_format(f"#{fps} fps")
    font.draw(font.TextSize.xs, fps_buffer.as_str(), x, bounds.y + 2.0, palette.dim)
    x += 66.0

    var proc_buffer: str_buffer[32]
    proc_buffer.assign_format(f"#{snapshot.processes.processes.len()} procs")
    font.draw(font.TextSize.xs, proc_buffer.as_str(), x, bounds.y + 2.0, palette.dim)
    x += 72.0

    if state.paused:
        draw.keycap(palette, x, bounds.y, "PAUSED")

    ## Toast takes the middle of the footer when active.
    if state.toast_active(now):
        draw.text_center(
            font.TextSize.xs,
            state.toast.as_str(),
            bounds.x + bounds.width / 2.0,
            bounds.y + 2.0,
            bounds.width * 0.40,
            palette.accent,
        )
    else:
        font.draw(
            font.TextSize.xs,
            if state.mainboard: "mainboard" else: theme_name,
            bounds.x + bounds.width / 2.0 - 30.0,
            bounds.y + 2.0,
            palette.dim,
        )

    ## Right-side shortcuts, laid out from the right edge.
    var right = bounds.x + bounds.width
    right = footer_hint(
        palette,
        right,
        bounds.y,
        "M",
        if state.mainboard: "dashboard" else: "mainboard",
    )
    right = footer_hint(palette, right, bounds.y, "Q", "quit")
    right = footer_hint(palette, right, bounds.y, "O", "options")
    let _ = footer_hint(palette, right, bounds.y, "F1", "help")


public function help_overlay(
    palette: theme.Theme,
    width: int,
    height: int,
) -> void:
    rl.draw_rectangle(0, 0, width, height, theme.color(0, 0, 0, 180))
    let card_width = 780.0
    let card_height = 500.0
    let bounds = layout.rect(
        (width - card_width) / 2.0,
        (height - card_height) / 2.0,
        card_width,
        card_height,
    )
    rl.draw_rectangle_rounded(bounds, 0.03, 12, palette.panel)
    rl.draw_rectangle_rounded_lines_ex(bounds, 0.03, 12, 1.0, palette.border_bright)
    font.draw(
        font.TextSize.lg, "MTop help", bounds.x + 28.0, bounds.y + 22.0, palette.accent
    )
    font.draw(
        font.TextSize.xs,
        "Esc or F1 closes",
        bounds.x + 28.0,
        bounds.y + 52.0,
        palette.dim,
    )
    rl.draw_line_ex(
        rl.Vector2(x = bounds.x + 28.0, y = bounds.y + 76.0),
        rl.Vector2(x = bounds.x + card_width - 28.0, y = bounds.y + 76.0),
        1.0,
        palette.border,
    )

    let left_x = bounds.x + 28.0
    let right_x = bounds.x + 410.0
    var y = bounds.y + 94.0
    help_section(palette, left_x, y, "NAVIGATION")
    y += 24.0
    help_line(palette, left_x, y, "Up / Down", "select process")
    y += 21.0
    help_line(palette, left_x, y, "Page Up / Page Down", "move one screen")
    y += 21.0
    help_line(palette, left_x, y, "Home / End", "first / last process")
    y += 21.0
    help_line(palette, left_x, y, "/  or  F", "focus the filter")
    y += 21.0
    help_line(palette, left_x, y, "Esc", "clear filter / close")
    y += 21.0

    y += 12.0
    help_section(palette, left_x, y, "PROCESSES")
    y += 24.0
    help_line(palette, left_x, y, "T", "tree view")
    y += 21.0
    help_line(palette, left_x, y, "S / R", "cycle sort / reverse")
    y += 21.0
    help_line(palette, left_x, y, "Space", "pause the process list")
    y += 21.0
    help_line(palette, left_x, y, "K", "signal menu")
    y += 21.0
    help_line(palette, left_x, y, "TERM / KILL", "inspector buttons")

    var ry = bounds.y + 94.0
    help_section(palette, right_x, ry, "VIEW")
    ry += 24.0
    help_line(palette, right_x, ry, "O / F2", "options")
    ry += 21.0
    help_line(palette, right_x, ry, "M", "3D mainboard")
    ry += 21.0
    help_line(palette, right_x, ry, "V / A", "reset / auto-orbit 3D")
    ry += 21.0
    help_line(palette, right_x, ry, "Arrows", "nudge 3D camera")
    ry += 21.0
    help_line(palette, right_x, ry, "N", "next network interface")
    ry += 21.0
    help_line(palette, right_x, ry, "Q", "quit")

    ry += 34.0
    help_section(palette, right_x, ry, "MOUSE")
    ry += 24.0
    help_line(palette, right_x, ry, "Click row", "select + inspect")
    ry += 21.0
    help_line(palette, right_x, ry, "Click header", "sort by column")
    ry += 21.0
    help_line(palette, right_x, ry, "Wheel", "scroll the table")
    ry += 21.0
    help_line(palette, right_x, ry, "Drag (3D)", "orbit the mainboard")
    ry += 21.0
    help_line(palette, right_x, ry, "Wheel (3D)", "zoom the mainboard")
    ry += 21.0
    help_line(palette, right_x, ry, "Click arrow", "collapse a tree node")
    ry += 28.0
    font.draw(
        font.TextSize.xs,
        "MTop reads /proc and /sys; it never writes to the monitored system.",
        right_x,
        ry,
        palette.dim,
    )


function footer_hint(
    palette: theme.Theme,
    right_x: float,
    y: float,
    key: str,
    label: str,
) -> float:
    let label_width = font.measure(font.TextSize.xs, label)
    let key_width = font.measure(font.TextSize.xs, key) + 10.0
    let total = label_width + key_width + 8.0
    let start = right_x - total
    let _ = draw.keycap(palette, start, y, key)
    font.draw(
        font.TextSize.xs,
        label,
        start + key_width + 6.0,
        y + 2.0,
        palette.dim,
    )
    return start - 14.0


function help_section(palette: theme.Theme, x: float, y: float, title: str) -> void:
    font.draw(font.TextSize.xs, title, x, y, palette.accent)


function help_line(
    palette: theme.Theme,
    x: float,
    y: float,
    keys: str,
    action: str,
) -> void:
    font.draw(font.TextSize.xs, keys, x, y, palette.text)
    font.draw(font.TextSize.xs, action, x + 168.0, y, palette.muted)


function current_clock(sink: ref[str_buffer[32]]) -> void:
    var raw = zero[array[char, 32]]
    let written = time.format_local_time_into(
        ptr_of(raw[0]), 32, "%H:%M:%S", time.now()
    )
    sink.clear()
    if written > 0:
        let value = unsafe: str(data = ptr_of(raw[0]), len = written)
        sink.assign(value)

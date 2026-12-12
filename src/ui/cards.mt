## The four data cards: CPU, memory, network, disks.

import data.sample as sample
import history
import format
import std.raylib as rl
import ui.draw as draw
import ui.font as font
import ui.layout as layout
import ui.theme as theme


public function cpu_card(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
    graph_seconds: int,
) -> void:
    let content = draw.card(palette, bounds, "CPU", palette.cpu_accent)
    let stats = snapshot.cpu

    var percent_buffer: str_buffer[32]
    format.format_percent(ref_of(percent_buffer), stats.total_percent, 1)
    font.draw(
        font.TextSize.xl, percent_buffer.as_str(), content.x, content.y, palette.text
    )
    let percent_width = font.measure(font.TextSize.xl, percent_buffer.as_str())
    font.draw(
        font.TextSize.xs,
        "TOTAL",
        content.x + percent_width + 8.0,
        content.y + 18.0,
        palette.muted,
    )

    ## Model name, one line, under the big number.
    draw.text_fitted(
        font.TextSize.sm,
        snapshot.system.cpu_model.as_str(),
        content.x,
        content.y + 38.0,
        content.width * 0.56,
        palette.muted,
    )

    ## Temperature / frequency / load pills on the right.
    var temp_buffer: str_buffer[32]
    format.format_temperature(ref_of(temp_buffer), stats.temp_c)
    var freq_buffer: str_buffer[32]
    format.format_frequency(ref_of(freq_buffer), stats.freq_mhz)
    var load_buffer: str_buffer[48]
    load_buffer.assign_format(f"#{snapshot.system.load1:.2}")
    let pill_y = content.y + 2.0
    var pill_right = content.x + content.width
    let load_width = 116.0
    let temp_width = 108.0
    let freq_width = 108.0
    if content.width > 520.0:
        draw.pill(
            palette,
            pill_right - load_width,
            pill_y,
            load_width,
            palette.accent2,
            "LOAD",
            load_buffer.as_str(),
        )
        pill_right -= load_width + 8.0
    draw.pill(
        palette,
        pill_right - temp_width,
        pill_y,
        temp_width,
        palette.warn,
        "TEMP",
        temp_buffer.as_str(),
    )
    pill_right -= temp_width + 8.0
    if content.width > 380.0:
        draw.pill(
            palette,
            pill_right - freq_width,
            pill_y,
            freq_width,
            palette.accent,
            "FREQ",
            freq_buffer.as_str(),
        )

    ## Total graph.  The card adapts to a short compact column: the graph gets
    ## whatever is left, and the core grid only appears when it can breathe.
    let graph_top = content.y + 58.0
    let available = content.y + content.height - graph_top
    if available < 18.0:
        return
    let show_cores = available > 96.0
    var graph_height = clamp_float(available, 24.0, 110.0)
    if show_cores:
        graph_height = clamp_float(available - 52.0, 48.0, 110.0)
    let graph_bounds = layout.rect(
        content.x,
        graph_top,
        content.width,
        graph_height,
    )
    let peak = stats.total_history.peak(12.0)
    draw.area_graph(
        palette,
        graph_bounds,
        ref_of(stats.total_history),
        peak,
        palette.cpu_lo,
        palette.cpu_hi,
        int<-graph_bounds.width,
        window_samples(graph_seconds, snapshot.interval_seconds),
        100.0,
    )
    var peak_buffer: str_buffer[32]
    format.format_percent(ref_of(peak_buffer), peak, 0)
    draw.text_right(
        font.TextSize.xs,
        peak_buffer.as_str(),
        graph_bounds.x + graph_bounds.width,
        graph_bounds.y + 2.0,
        80.0,
        palette.dim,
    )

    if not show_cores:
        return
    ## Core heat grid.
    let core_top = graph_bounds.y + graph_bounds.height + 10.0
    let core_bottom = content.y + content.height
    if core_bottom - core_top < 22.0:
        return
    var columns = int<-((content.width + 6.0) / 46.0)
    if columns < 4:
        columns = 4
    let cell_gap = 5.0
    let cell_width = (content.width - cell_gap * (columns - 1)) / columns
    let cell_height = 26.0
    var rows = int<-((core_bottom - core_top + cell_gap) / (cell_height + cell_gap))
    if rows < 1:
        rows = 1
    let capacity = columns * rows
    let core_count = stats.core_count
    var shown = core_count
    if shown > capacity:
        shown = capacity
    var index: int = 0
    while index < shown:
        let column = index % columns
        let row = index / columns
        let x = content.x + column * (cell_width + cell_gap)
        let y = core_top + row * (cell_height + cell_gap)
        let cell = layout.rect(x, y, cell_width, cell_height)
        rl.draw_rectangle_rounded(cell, 0.18, 6, palette.panel_alt)
        let percent = stats.cores[index]
        let heat = theme.heat(palette, percent)
        let fill_height = cell_height * clamp_float(percent / 100.0, 0.0, 1.0)
        if fill_height > 0.0:
            rl.draw_rectangle_rounded(
                layout.rect(x, y + cell_height - fill_height, cell_width, fill_height),
                0.18,
                6,
                theme.dimmed(heat, 80),
            )
        rl.draw_rectangle_rec(
            layout.rect(
                x + 3.0,
                y + cell_height - 3.0,
                (cell_width - 6.0) * percent / 100.0,
                2.0,
            ),
            heat,
        )
        var label_buffer: str_buffer[16]
        label_buffer.assign_format(f"#{index}")
        font.draw(
            font.TextSize.xs, label_buffer.as_str(), x + 4.0, y + 3.0, palette.muted
        )
        var value_buffer: str_buffer[16]
        format.format_percent(ref_of(value_buffer), percent, 0)
        draw.text_right(
            font.TextSize.xs,
            value_buffer.as_str(),
            x + cell_width - 4.0,
            y + 3.0,
            cell_width - 20.0,
            palette.text,
        )
        index += 1
    if shown < core_count:
        var more_buffer: str_buffer[32]
        more_buffer.assign_format(f"+#{core_count - shown} more")
        draw.text_right(
            font.TextSize.xs,
            more_buffer.as_str(),
            content.x + content.width,
            core_bottom - 10.0,
            120.0,
            palette.dim,
        )


public function memory_card(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
) -> void:
    let content = draw.card(palette, bounds, "MEMORY", palette.mem_accent)
    let memory = snapshot.memory

    var percent_buffer: str_buffer[32]
    format.format_percent(ref_of(percent_buffer), memory.used_percent, 1)
    font.draw(
        font.TextSize.xl, percent_buffer.as_str(), content.x, content.y, palette.text
    )
    var total_buffer: str_buffer[48]
    var used_buffer: str_buffer[32]
    format.format_bytes(ref_of(used_buffer), memory.used)
    var capacity_buffer: str_buffer[32]
    format.format_bytes(ref_of(capacity_buffer), memory.total)
    total_buffer.assign_format(f"#{used_buffer.as_str()} / #{capacity_buffer.as_str()}")
    draw.text_right(
        font.TextSize.sm,
        total_buffer.as_str(),
        content.x + content.width,
        content.y + 10.0,
        180.0,
        palette.muted,
    )

    ## Used bar.
    let bar_y = content.y + 38.0
    let used_bar = layout.rect(content.x, bar_y, content.width, 8.0)
    draw.meter(palette, used_bar, memory.used_percent / 100.0, palette.mem_used)

    if content.height < 92.0:
        return

    ## Available bar split into cached and free.
    var free_width = 0.0
    var cached_width = 0.0
    if memory.total > 0:
        let cached_ratio = double<-memory.cached / double<-memory.total
        let available_ratio = double<-memory.available / double<-memory.total
        cached_width = content.width * float<-cached_ratio
        free_width = content.width * float<-available_ratio
    let avail_bar = layout.rect(content.x, bar_y + 14.0, content.width, 5.0)
    rl.draw_rectangle_rounded(avail_bar, 0.5, 8, palette.meter_bg)
    if cached_width > 0.0:
        rl.draw_rectangle_rounded(
            layout.rect(
                avail_bar.x,
                avail_bar.y,
                clamp_float(cached_width, 0.0, avail_bar.width),
                avail_bar.height,
            ),
            0.5,
            8,
            palette.mem_cached,
        )
    if free_width > cached_width:
        rl.draw_rectangle_rounded(
            layout.rect(
                avail_bar.x + cached_width,
                avail_bar.y,
                free_width - cached_width,
                avail_bar.height,
            ),
            0.5,
            8,
            theme.dimmed(palette.mem_free, 200),
        )

    if content.height < 148.0:
        return

    ## Legend.
    var legend_y = content.y + 74.0
    var used_value: str_buffer[32]
    var available_value: str_buffer[32]
    var cached_value: str_buffer[32]
    var free_value: str_buffer[32]
    format.format_bytes(ref_of(used_value), memory.used)
    format.format_bytes(ref_of(available_value), memory.available)
    format.format_bytes(ref_of(cached_value), memory.cached)
    format.format_bytes(ref_of(free_value), memory.free)
    draw_legend_row(
        palette,
        content.x,
        legend_y,
        content.width,
        palette.mem_used,
        "USED",
        used_value.as_str(),
        memory.used_percent,
    )
    legend_y += 22.0
    draw_legend_row(
        palette,
        content.x,
        legend_y,
        content.width,
        palette.mem_available,
        "AVAILABLE",
        available_value.as_str(),
        memory.available_percent,
    )
    legend_y += 22.0
    draw_legend_row(
        palette,
        content.x,
        legend_y,
        content.width,
        palette.mem_cached,
        "CACHED",
        cached_value.as_str(),
        memory.cached_percent,
    )
    legend_y += 22.0
    draw_legend_row(
        palette,
        content.x,
        legend_y,
        content.width,
        palette.mem_free,
        "FREE",
        free_value.as_str(),
        memory.free_percent,
    )

    ## Swap and GPU at the bottom, when there is room.
    if memory.swap_total > 0 and content.height > 210.0:
        let swap_y = legend_y + 28.0
        var swap_left: str_buffer[32]
        var swap_total: str_buffer[32]
        format.format_bytes(ref_of(swap_left), memory.swap_used)
        format.format_bytes(ref_of(swap_total), memory.swap_total)
        var swap_label: str_buffer[64]
        swap_label.assign_format(f"SWAP #{swap_left.as_str()} / #{swap_total.as_str()}")
        font.draw(
            font.TextSize.xs, swap_label.as_str(), content.x, swap_y, palette.muted
        )
        draw.meter(
            palette,
            layout.rect(content.x, swap_y + 16.0, content.width, 5.0),
            memory.swap_percent / 100.0,
            palette.warn,
        )

    if snapshot.gpu.valid and content.height > 250.0:
        let gpu_y = content.y + content.height - 18.0
        var gpu_buffer: str_buffer[96]
        var vram_used: str_buffer[24]
        var vram_total: str_buffer[24]
        format.format_bytes(ref_of(vram_used), snapshot.gpu.mem_used)
        format.format_bytes(ref_of(vram_total), snapshot.gpu.mem_total)
        gpu_buffer.assign_format(f"GPU #{snapshot.gpu.utilization:.0}%  ")
        gpu_buffer.append(vram_used.as_str())
        gpu_buffer.append(" / ")
        gpu_buffer.append(vram_total.as_str())
        font.draw(
            font.TextSize.xs, gpu_buffer.as_str(), content.x, gpu_y, palette.muted
        )
        draw.meter(
            palette,
            layout.rect(content.x + content.width - 90.0, gpu_y + 5.0, 90.0, 4.0),
            snapshot.gpu.utilization / 100.0,
            palette.proc_accent,
        )


function draw_legend_row(
    palette: theme.Theme,
    x: float,
    y: float,
    width: float,
    dot: rl.Color,
    label: str,
    value: str,
    percent: float,
) -> void:
    rl.draw_circle_v(rl.Vector2(x = x + 4.0, y = y + 7.0), 3.0, dot)
    font.draw(font.TextSize.xs, label, x + 14.0, y, palette.muted)
    var percent_buffer: str_buffer[16]
    format.format_percent(ref_of(percent_buffer), percent, 0)
    draw.text_right(
        font.TextSize.xs,
        percent_buffer.as_str(),
        x + width,
        y,
        46.0,
        palette.dim,
    )
    draw.text_right(
        font.TextSize.xs,
        value,
        x + width - 52.0,
        y,
        width - 120.0,
        palette.text,
    )


public function network_card(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
    graph_seconds: int,
) -> void:
    let content = draw.card(palette, bounds, "NETWORK", palette.net_accent)
    match snapshot.network.selected_interface():
        Option.none:
            font.draw(
                font.TextSize.sm,
                "no active interface",
                content.x,
                content.y + 8.0,
                palette.dim,
            )
            return
        Option.some as payload:
            let iface = payload.value
            var name_buffer: str_buffer[64]
            name_buffer.assign(iface.name.as_str())
            if iface.ipv4.len() > 0:
                name_buffer.append("  ")
                name_buffer.append(iface.ipv4.as_str())
            draw.text_right(
                font.TextSize.xs,
                name_buffer.as_str(),
                content.x + content.width,
                content.y - 21.0,
                240.0,
                palette.muted,
            )
            let half = (content.height - 12.0) / 2.0
            let down_bounds = layout.rect(content.x, content.y, content.width, half)
            let up_bounds = layout.rect(
                content.x, content.y + half + 12.0, content.width, half
            )

            draw_rate_block(
                palette,
                down_bounds,
                "DOWN",
                iface.rx_rate,
                iface.rx_session,
                ref_of(snapshot.network.down_history),
                palette.net_down,
                true,
                window_samples(graph_seconds, snapshot.interval_seconds),
            )
            draw_rate_block(
                palette,
                up_bounds,
                "UP",
                iface.tx_rate,
                iface.tx_session,
                ref_of(snapshot.network.up_history),
                palette.net_up,
                false,
                window_samples(graph_seconds, snapshot.interval_seconds),
            )


function draw_compact_rate(
    palette: theme.Theme,
    x: float,
    y: float,
    width: float,
    label: str,
    rate: double,
    session: ulong,
    accent: rl.Color,
    download: bool,
) -> void:
    var arrow = "↓"
    if not download:
        arrow = "↑"
    font.draw(font.TextSize.xs, arrow, x, y + 3.0, accent)
    font.draw(font.TextSize.xs, label, x + 14.0, y + 3.0, palette.muted)
    var rate_buffer: str_buffer[32]
    format.format_rate(ref_of(rate_buffer), rate)
    font.draw(font.TextSize.sm, rate_buffer.as_str(), x + 68.0, y + 1.0, palette.text)
    var session_buffer: str_buffer[48]
    var transfer_buffer: str_buffer[32]
    format.format_transfer(ref_of(transfer_buffer), session)
    session_buffer.assign_format(f"total #{transfer_buffer.as_str()}")
    draw.text_right(
        font.TextSize.xs,
        session_buffer.as_str(),
        x + width,
        y + 3.0,
        170.0,
        palette.dim,
    )


function draw_rate_block(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    label: str,
    rate: double,
    session: ulong,
    samples: ref[history.History],
    accent: rl.Color,
    download: bool,
    limit: int,
) -> void:
    let label_y = bounds.y
    var arrow = "↓"
    if not download:
        arrow = "↑"
    font.draw(font.TextSize.xs, arrow, bounds.x, label_y, accent)
    font.draw(font.TextSize.xs, label, bounds.x + 14.0, label_y, palette.muted)

    var rate_buffer: str_buffer[32]
    format.format_rate(ref_of(rate_buffer), rate)
    font.draw(
        font.TextSize.lg, rate_buffer.as_str(), bounds.x, label_y + 16.0, palette.text
    )
    var session_buffer: str_buffer[48]
    var transfer_buffer: str_buffer[32]
    format.format_transfer(ref_of(transfer_buffer), session)
    session_buffer.assign_format(f"total #{transfer_buffer.as_str()}")
    draw.text_right(
        font.TextSize.xs,
        session_buffer.as_str(),
        bounds.x + bounds.width,
        label_y + 20.0,
        170.0,
        palette.dim,
    )
    let graph_bounds = layout.rect(
        bounds.x,
        label_y + 44.0,
        bounds.width,
        bounds.height - 44.0,
    )
    if graph_bounds.height < 10.0:
        return
    let peak = samples.peak(1024.0)
    draw.area_graph(
        palette,
        graph_bounds,
        samples,
        peak,
        palette.panel_alt,
        accent,
        int<-graph_bounds.width,
        limit,
    )


public function disk_card(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
) -> void:
    let content = draw.card(palette, bounds, "DISKS", palette.disk_accent)
    var read_buffer: str_buffer[32]
    var write_buffer: str_buffer[32]
    format.format_rate(ref_of(read_buffer), snapshot.disks.read_rate)
    format.format_rate(ref_of(write_buffer), snapshot.disks.write_rate)
    var io_buffer: str_buffer[80]
    io_buffer.assign_format(f"R #{read_buffer.as_str()}   W #{write_buffer.as_str()}")
    draw.text_right(
        font.TextSize.xs,
        io_buffer.as_str(),
        content.x + content.width,
        content.y - 21.0,
        260.0,
        palette.muted,
    )

    if snapshot.disks.mounts.len() == 0:
        font.draw(
            font.TextSize.sm,
            "no real filesystems",
            content.x,
            content.y + 8.0,
            palette.dim,
        )
        return

    let row_height = 38.0
    var rows = int<-(content.height / row_height)
    if rows < 1:
        rows = 1
    var count = int<-snapshot.disks.mounts.len()
    if count > rows:
        count = rows
    var index: int = 0
    while index < count:
        match snapshot.disks.mounts.at(ptr_uint<-index):
            Option.some as payload:
                let mount = payload.value
                let y = content.y + index * row_height
                draw.text_fitted(
                    font.TextSize.sm,
                    mount.name.as_str(),
                    content.x,
                    y,
                    content.width * 0.45,
                    palette.text,
                )
                var percent_buffer: str_buffer[16]
                format.format_percent(ref_of(percent_buffer), mount.used_percent, 0)
                draw.text_right(
                    font.TextSize.xs,
                    percent_buffer.as_str(),
                    content.x + content.width,
                    y + 2.0,
                    44.0,
                    palette.muted,
                )
                let bar = layout.rect(content.x, y + 19.0, content.width, 5.0)
                draw.meter(
                    palette, bar, mount.used_percent / 100.0, palette.disk_accent
                )
                var usage_buffer: str_buffer[64]
                var used_buffer: str_buffer[24]
                var total_buffer: str_buffer[24]
                format.format_bytes(ref_of(used_buffer), mount.used)
                format.format_bytes(ref_of(total_buffer), mount.total)
                usage_buffer.assign_format(
                    f"#{used_buffer.as_str()} / #{total_buffer.as_str()}"
                )
                font.draw(
                    font.TextSize.xs,
                    usage_buffer.as_str(),
                    content.x,
                    y + 26.0,
                    palette.dim,
                )
                if mount.has_io:
                    var mount_io: str_buffer[48]
                    var mr: str_buffer[24]
                    var mw: str_buffer[24]
                    format.format_rate(ref_of(mr), mount.read_rate)
                    format.format_rate(ref_of(mw), mount.write_rate)
                    mount_io.assign_format(f"#{mr.as_str()} / #{mw.as_str()}")
                    draw.text_right(
                        font.TextSize.xs,
                        mount_io.as_str(),
                        content.x + content.width,
                        y + 26.0,
                        200.0,
                        palette.dim,
                    )
            Option.none:
                pass
        index += 1

    if int<-snapshot.disks.mounts.len() > count:
        var more_buffer: str_buffer[32]
        more_buffer.assign_format(f"+#{int<-snapshot.disks.mounts.len() - count} more")
        draw.text_right(
            font.TextSize.xs,
            more_buffer.as_str(),
            content.x + content.width,
            content.y + content.height - 10.0,
            120.0,
            palette.dim,
        )


function window_samples(graph_seconds: int, interval_seconds: double) -> int:
    if interval_seconds <= 0.0:
        return graph_seconds
    let count = graph_seconds / interval_seconds
    if count < 1.0:
        return 1
    if count > 1024.0:
        return 1024
    return int<-count


public function clamp_float(value: float, low: float, high: float) -> float:
    if value < low:
        return low
    if value > high:
        return high
    return value

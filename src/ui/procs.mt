## Process table, filter bar, tree rows, and the inspector.

import data.proc as procs
import data.sample as sample
import format
import std.raygui as gui
import std.raylib as rl
import ui.draw as draw
import ui.font as font
import ui.layout as layout
import ui.theme as theme
import view

const ROW_HEIGHT: float = 26.0
const HEADER_HEIGHT: float = 28.0
const FILTER_HEIGHT: float = 30.0
const INSPECTOR_GAP: float = 16.0

public struct Metrics:
    content: rl.Rectangle
    table: rl.Rectangle
    inspector: rl.Rectangle
    filter: rl.Rectangle
    rows_top: float
    inspector_width: float
    visible_rows: int

    pid_x: float
    pid_w: float
    user_x: float
    user_w: float
    cpu_x: float
    cpu_w: float
    mem_x: float
    mem_w: float
    thr_x: float
    thr_w: float
    state_x: float
    state_w: float
    command_x: float
    command_w: float
    show_user: bool
    show_thr: bool
    show_state: bool


public function content_of(bounds: rl.Rectangle) -> rl.Rectangle:
    return layout.rect(
        bounds.x + 16.0,
        bounds.y + 44.0,
        bounds.width - 32.0,
        bounds.height - 58.0,
    )


public function metrics_for(
    bounds: rl.Rectangle,
    state: ref[view.State],
) -> Metrics:
    let content = content_of(bounds)
    var inspector_width = 0.0
    if state.show_details and content.width > 720.0:
        inspector_width = 330.0
        if content.width > 1100.0:
            inspector_width = 380.0
    var table_width = content.width
    if inspector_width > 0.0:
        table_width = content.width - inspector_width - INSPECTOR_GAP
    let table = layout.rect(
        content.x,
        content.y + FILTER_HEIGHT + 8.0,
        table_width,
        content.height - FILTER_HEIGHT - 8.0,
    )
    let inspector = layout.rect(
        content.x + content.width - inspector_width,
        content.y,
        inspector_width,
        content.height,
    )

    let roomy = table_width > 780.0
    let medium = table_width > 640.0
    let pid_w = 54.0
    let user_w = if roomy: 94.0 else: 0.0
    let cpu_w = if medium: 62.0 else: 56.0
    let mem_w = if medium: 82.0 else: 72.0
    let thr_w = if table_width > 900.0: 42.0 else: 0.0
    let state_w = if table_width > 840.0: 36.0 else: 0.0
    var x = table.x
    let pid_x = x
    x += pid_w
    let user_x = x
    x += user_w
    let cpu_x = x
    x += cpu_w
    let mem_x = x
    x += mem_w
    let thr_x = x
    x += thr_w
    let state_x = x
    x += state_w
    let command_x = x
    let command_w = table.x + table.width - x
    let visible = int<-((table.height - HEADER_HEIGHT) / ROW_HEIGHT)
    return Metrics(
        content = content,
        table = table,
        inspector = inspector,
        filter = layout.rect(content.x, content.y, content.width * 0.46, 26.0),
        rows_top = table.y + HEADER_HEIGHT,
        inspector_width = inspector_width,
        visible_rows = if visible > 0: visible else: 1,
        pid_x = pid_x,
        pid_w = pid_w,
        user_x = user_x,
        user_w = user_w,
        cpu_x = cpu_x,
        cpu_w = cpu_w,
        mem_x = mem_x,
        mem_w = mem_w,
        thr_x = thr_x,
        thr_w = thr_w,
        state_x = state_x,
        state_w = state_w,
        command_x = command_x,
        command_w = command_w,
        show_user = user_w > 0.0,
        show_thr = thr_w > 0.0,
        show_state = state_w > 0.0,
    )


public function visible_rows_for(
    bounds: rl.Rectangle,
    state: ref[view.State],
) -> int:
    return metrics_for(bounds, state).visible_rows


public function draw(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
    state: ref[view.State],
) -> void:
    let title = if state.paused: "PROCESSES  ·  PAUSED" else: "PROCESSES"
    let content = draw.card(palette, bounds, title, palette.proc_accent)
    let metrics = metrics_for(bounds, state)
    let count = snapshot.processes.processes.len()
    var count_buffer: str_buffer[48]
    if state.filter().len > 0:
        count_buffer.assign_format(f"#{state.rows.len()} / #{count}")
    else:
        count_buffer.assign_format(f"#{count} processes")
    draw.text_right(
        font.TextSize.xs,
        count_buffer.as_str(),
        content.x + content.width,
        content.y - 21.0,
        220.0,
        palette.muted,
    )

    draw_filter(palette, metrics, state)
    draw_header(palette, metrics, state)

    if state.rows_dirty:
        state.rebuild(snapshot)
    if state.rows.len() == 0:
        font.draw(
            font.TextSize.sm,
            "no matching process",
            metrics.table.x + 8.0,
            metrics.rows_top + 8.0,
            palette.dim,
        )
    else:
        draw_rows(palette, metrics, snapshot, state)
    if metrics.inspector_width > 0.0:
        draw_inspector(palette, metrics, snapshot, state)


function draw_filter(
    palette: theme.Theme,
    metrics: Metrics,
    state: ref[view.State],
) -> void:
    let bounds = metrics.filter
    ## Raygui's text box is the one widget where its internal focus handling is
    ## better than a hand-rolled editor.
    var before: str_buffer[128]
    before.assign(state.filter_buffer.as_str())
    if state.filter_focus:
        gui.set_state(gui.State.STATE_FOCUSED)
        state.filter_focus = false
    let _ = gui.text_box(bounds, state.filter_buffer, false)
    ## Raygui's text box keeps a white default border on some style resets;
    ## a plain frame from the app palette is both consistent and cheaper.
    rl.draw_rectangle_lines_ex(bounds, 1.0, palette.border_bright)
    if not before.as_str().equal(state.filter_buffer.as_str()):
        state.rows_dirty = true
    let mouse = rl.get_mouse_position()
    if rl.is_mouse_button_pressed(rl.MouseButton.MOUSE_BUTTON_LEFT):
        if in_rect(
            layout.rect(
                bounds.x - 2.0, bounds.y - 2.0, bounds.width + 4.0, bounds.height + 4.0
            ),
            mouse,
        ):
            state.filter_editing = true
        else:
            state.filter_editing = false

    ## A magnifier-free label is clearer at this size than an icon font.
    font.draw(font.TextSize.xs, "FILTER", bounds.x, bounds.y - 13.0, palette.dim)
    let clear_x = bounds.x + bounds.width + 8.0
    if state.filter().len > 0:
        if gui.button(
            layout.rect(clear_x, bounds.y, 26.0, 26.0), "x"
        ) > 0:
            state.clear_filter()
            state.filter_buffer.clear()
    if state.filter().len > 0:
        var hint_buffer: str_buffer[64]
        hint_buffer.assign_format(f"#{state.filter()}  ·  Esc clears")
        font.draw(
            font.TextSize.xs,
            hint_buffer.as_str(),
            clear_x + 34.0,
            bounds.y + 7.0,
            palette.dim,
        )


function draw_header(
    palette: theme.Theme,
    metrics: Metrics,
    state: ref[view.State],
) -> void:
    let y = metrics.table.y + 5.0
    header_label(
        palette,
        metrics.pid_x,
        metrics.pid_w,
        y,
        "PID",
        state.sort == procs.ProcSort.pid,
        state.reverse,
    )
    if metrics.show_user:
        header_label(
            palette,
            metrics.user_x,
            metrics.user_w,
            y,
            "USER",
            state.sort == procs.ProcSort.user,
            state.reverse,
        )
    header_label(
        palette,
        metrics.cpu_x,
        metrics.cpu_w,
        y,
        "CPU%",
        state.sort == procs.ProcSort.cpu,
        state.reverse,
    )
    header_label(
        palette,
        metrics.mem_x,
        metrics.mem_w,
        y,
        "MEM",
        state.sort == procs.ProcSort.memory,
        state.reverse,
    )
    if metrics.show_thr:
        header_label(
            palette,
            metrics.thr_x,
            metrics.thr_w,
            y,
            "THR",
            state.sort == procs.ProcSort.threads,
            state.reverse,
        )
    if metrics.show_state:
        header_label(
            palette,
            metrics.state_x,
            metrics.state_w,
            y,
            "S",
            state.sort == procs.ProcSort.state,
            state.reverse,
        )
    header_label(
        palette,
        metrics.command_x,
        metrics.command_w,
        y,
        "COMMAND",
        state.sort == procs.ProcSort.name,
        state.reverse,
    )
    rl.draw_line_ex(
        rl.Vector2(x = metrics.table.x, y = metrics.rows_top - 3.0),
        rl.Vector2(
            x = metrics.table.x + metrics.table.width, y = metrics.rows_top - 3.0
        ),
        1.0,
        palette.border,
    )

    ## Header clicks.
    if rl.is_mouse_button_pressed(rl.MouseButton.MOUSE_BUTTON_LEFT):
        let mouse = rl.get_mouse_position()
        if mouse.y >= metrics.table.y and mouse.y < metrics.rows_top:
            if in_range(mouse.x, metrics.pid_x, metrics.pid_w):
                state.set_sort(procs.ProcSort.pid)
            else if (
                metrics.show_user
                and in_range(mouse.x, metrics.user_x, metrics.user_w)
            ):
                state.set_sort(procs.ProcSort.user)
            else if in_range(mouse.x, metrics.cpu_x, metrics.cpu_w):
                state.set_sort(procs.ProcSort.cpu)
            else if in_range(mouse.x, metrics.mem_x, metrics.mem_w):
                state.set_sort(procs.ProcSort.memory)
            else if (
                metrics.show_thr
                and in_range(mouse.x, metrics.thr_x, metrics.thr_w)
            ):
                state.set_sort(procs.ProcSort.threads)
            else if (
                metrics.show_state
                and in_range(mouse.x, metrics.state_x, metrics.state_w)
            ):
                state.set_sort(procs.ProcSort.state)
            else if mouse.x >= metrics.command_x:
                state.set_sort(procs.ProcSort.name)


function header_label(
    palette: theme.Theme,
    x: float,
    width: float,
    y: float,
    label: str,
    active: bool,
    reverse: bool,
) -> void:
    let color = if active: palette.accent else: palette.muted
    let prefix = if active and reverse: "▼ " else: "  "
    var text_buffer: str_buffer[16]
    text_buffer.assign(label)
    if active and not reverse:
        text_buffer.assign("▲ ")
        text_buffer.append(label)
    let _ = prefix
    draw.text_fitted(font.TextSize.xs, text_buffer.as_str(), x, y, width - 4.0, color)


function draw_rows(
    palette: theme.Theme,
    metrics: Metrics,
    snapshot: ref[sample.Snapshot],
    state: ref[view.State],
) -> void:
    let mouse = rl.get_mouse_position()
    let hover_offset = row_at(metrics, mouse)
    let hover_row = if hover_offset >= 0: state.scroll + hover_offset else: -1
    let selected = state.selected_index()
    let rows = state.rows.len()
    var scroll = state.scroll
    if scroll < 0:
        scroll = 0
    if int<-rows > metrics.visible_rows and scroll > int<-rows - metrics.visible_rows:
        scroll = int<-rows - metrics.visible_rows
    state.scroll = scroll

    var row: int = 0
    while row < metrics.visible_rows:
        let index = scroll + row
        if index >= int<-rows:
            break
        match state.rows.at(ptr_uint<-index):
            Option.none:
                break
            Option.some as row_payload:
                let tree_row = row_payload.value
                let y = metrics.rows_top + row * ROW_HEIGHT
                let row_rect = layout.rect(
                    metrics.table.x, y, metrics.table.width, ROW_HEIGHT
                )
                if index == selected:
                    rl.draw_rectangle_rounded(
                        row_rect, 0.15, 6, palette.selection
                    )
                else if hover_row == index:
                    rl.draw_rectangle_rounded(
                        row_rect, 0.15, 6, palette.panel_alt
                    )
                match snapshot.processes.find(tree_row.pid):
                    Option.none:
                        pass
                    Option.some as process_payload:
                        draw_process_row(
                            palette,
                            metrics,
                            process_payload.value,
                            tree_row,
                            y,
                            index == selected,
                        )
        row += 1

    ## Wheel scroll.
    let wheel = rl.get_mouse_wheel_move()
    if wheel != 0.0 and in_rect(metrics.table, mouse):
        let direction = if wheel > 0.0: -3 else: 3
        state.scroll += direction
        if state.scroll < 0:
            state.scroll = 0
        if (
            int<-rows > metrics.visible_rows
            and state.scroll > int<-rows - metrics.visible_rows
        ):
            state.scroll = int<-rows - metrics.visible_rows

    ## Row clicks.
    if rl.is_mouse_button_pressed(rl.MouseButton.MOUSE_BUTTON_LEFT):
        let clicked = row_at(metrics, mouse)
        if clicked >= 0:
            let absolute = state.scroll + clicked
            match state.rows.at(ptr_uint<-absolute):
                Option.some as row_payload:
                    let tree_row = row_payload.value
                    let arrow_x = metrics.command_x + tree_row.depth * 14.0 + 14.0
                    if tree_row.has_children and mouse.x < arrow_x:
                        snapshot.processes.toggle_collapsed(tree_row.pid)
                        state.rows_dirty = true
                    else:
                        state.selected_pid = tree_row.pid
                Option.none:
                    pass


function draw_process_row(
    palette: theme.Theme,
    metrics: Metrics,
    process: procs.Process,
    tree_row: procs.ProcRow,
    y: float,
    selected: bool,
) -> void:
    let text_y = y + 4.0
    let primary = if selected: palette.selection_text else: palette.text
    let secondary = if selected: palette.selection_text else: palette.muted

    var pid_buffer: str_buffer[16]
    pid_buffer.assign_format(f"#{process.pid}")
    font.draw(
        font.TextSize.xs,
        pid_buffer.as_str(),
        metrics.pid_x,
        text_y + 2.0,
        secondary,
    )
    if metrics.show_user:
        draw.text_fitted(
            font.TextSize.xs,
            process.user.as_str(),
            metrics.user_x,
            text_y + 2.0,
            metrics.user_w - 6.0,
            secondary,
        )
    var cpu_buffer: str_buffer[16]
    format.format_percent(ref_of(cpu_buffer), process.cpu_percent, 1)
    draw.text_right(
        font.TextSize.xs,
        cpu_buffer.as_str(),
        metrics.cpu_x + metrics.cpu_w - 6.0,
        text_y + 2.0,
        metrics.cpu_w - 8.0,
        theme.heat(palette, process.cpu_percent),
    )
    var mem_buffer: str_buffer[24]
    format.format_bytes(ref_of(mem_buffer), process.rss_bytes)
    draw.text_right(
        font.TextSize.xs,
        mem_buffer.as_str(),
        metrics.mem_x + metrics.mem_w - 6.0,
        text_y + 2.0,
        metrics.mem_w - 6.0,
        primary,
    )
    if metrics.show_thr:
        var thread_buffer: str_buffer[16]
        thread_buffer.assign_format(f"#{process.threads}")
        draw.text_right(
            font.TextSize.xs,
            thread_buffer.as_str(),
            metrics.thr_x + metrics.thr_w - 4.0,
            text_y + 2.0,
            metrics.thr_w,
            secondary,
        )
    if metrics.show_state:
        var state_buffer: str_buffer[4]
        state_buffer.append(" ")
        state_buffer.append(process_state_text(process.state))
        font.draw(
            font.TextSize.xs,
            state_buffer.as_str(),
            metrics.state_x,
            text_y + 2.0,
            process_state_color(palette, process.state),
        )

    ## Tree indentation and a hand-drawn chevron.  No glyph dependency.
    var indent_x = metrics.command_x + tree_row.depth * 14.0
    if tree_row.depth > 0:
        rl.draw_line_ex(
            rl.Vector2(x = indent_x - 7.0, y = y + 6.0),
            rl.Vector2(x = indent_x - 7.0, y = y + ROW_HEIGHT - 4.0),
            1.0,
            palette.border_bright,
        )
        rl.draw_line_ex(
            rl.Vector2(x = indent_x - 7.0, y = y + ROW_HEIGHT / 2.0),
            rl.Vector2(x = indent_x - 2.0, y = y + ROW_HEIGHT / 2.0),
            1.0,
            palette.border_bright,
        )
    if tree_row.has_children:
        draw_chevron(palette, indent_x, y + ROW_HEIGHT / 2.0, process.collapsed)
        indent_x += 14.0
    let command_width = metrics.command_x + metrics.command_w - indent_x
    draw.text_fitted(
        font.TextSize.sm,
        process.cmd.as_str(),
        indent_x,
        y + 3.0,
        command_width,
        primary,
    )


function draw_chevron(
    palette: theme.Theme,
    x: float,
    center_y: float,
    collapsed: bool,
) -> void:
    let color = palette.muted
    if collapsed:
        rl.draw_line_ex(
            rl.Vector2(x = x + 2.0, y = center_y - 4.0),
            rl.Vector2(x = x + 7.0, y = center_y),
            1.5,
            color,
        )
        rl.draw_line_ex(
            rl.Vector2(x = x + 7.0, y = center_y),
            rl.Vector2(x = x + 2.0, y = center_y + 4.0),
            1.5,
            color,
        )
    else:
        rl.draw_line_ex(
            rl.Vector2(x = x + 2.0, y = center_y - 2.0),
            rl.Vector2(x = x + 7.0, y = center_y + 3.0),
            1.5,
            color,
        )
        rl.draw_line_ex(
            rl.Vector2(x = x + 7.0, y = center_y + 3.0),
            rl.Vector2(x = x + 12.0, y = center_y - 2.0),
            1.5,
            color,
        )


function draw_inspector(
    palette: theme.Theme,
    metrics: Metrics,
    snapshot: ref[sample.Snapshot],
    state: ref[view.State],
) -> void:
    let bounds = metrics.inspector
    rl.draw_line_ex(
        rl.Vector2(x = bounds.x - INSPECTOR_GAP / 2.0, y = bounds.y),
        rl.Vector2(
            x = bounds.x - INSPECTOR_GAP / 2.0, y = bounds.y + bounds.height
        ),
        1.0,
        palette.border,
    )
    if not state.details.valid:
        font.draw(
            font.TextSize.sm,
            "select a process",
            bounds.x,
            bounds.y + 8.0,
            palette.dim,
        )
        return

    let details = state.details
    var name = details.name.as_str()
    if name.len == 0:
        name = details.cmd.as_str()
    draw.text_fitted(
        font.TextSize.lg, name, bounds.x, bounds.y, bounds.width, palette.text
    )
    var id_buffer: str_buffer[64]
    var cpu_buffer: str_buffer[16]
    format.format_percent(ref_of(cpu_buffer), details.cpu_percent, 1)
    id_buffer.assign_format(
        f"PID #{details.pid}   CPU #{cpu_buffer.as_str()}   #{details.threads} threads"
    )
    font.draw(
        font.TextSize.xs, id_buffer.as_str(), bounds.x, bounds.y + 30.0, palette.muted
    )

    var command_y = bounds.y + 50.0
    command_y = draw_wrapped(
        details.cmd.as_str(),
        bounds.x,
        command_y,
        bounds.width,
        3,
        palette.dim,
    )

    var info_y = command_y + 6.0
    let row_height = 20.0
    var state_text: str_buffer[24]
    state_text.assign(state_text_for(details.state))
    info_row(palette, bounds.x, info_y, bounds.width, "STATE", state_text.as_str())
    info_y += row_height
    info_row(palette, bounds.x, info_y, bounds.width, "USER", details.user.as_str())
    info_y += row_height
    var ppid_buffer: str_buffer[16]
    ppid_buffer.assign_format(f"#{details.ppid}")
    info_row(palette, bounds.x, info_y, bounds.width, "PARENT", ppid_buffer.as_str())
    info_y += row_height
    var nice_buffer: str_buffer[16]
    nice_buffer.assign_format(f"#{details.nice}")
    info_row(palette, bounds.x, info_y, bounds.width, "NICE", nice_buffer.as_str())
    info_y += row_height
    var duration_buffer: str_buffer[32]
    format.format_duration(ref_of(duration_buffer), details.started_seconds_ago)
    info_row(
        palette,
        bounds.x,
        info_y,
        bounds.width,
        "STARTED",
        duration_buffer.as_str(),
    )
    info_y += row_height
    var rss_buffer: str_buffer[24]
    format.format_bytes(ref_of(rss_buffer), details.vm_rss)
    info_row(palette, bounds.x, info_y, bounds.width, "RESIDENT", rss_buffer.as_str())
    info_y += row_height
    var vsz_buffer: str_buffer[24]
    format.format_bytes(ref_of(vsz_buffer), details.vm_size)
    info_row(palette, bounds.x, info_y, bounds.width, "VIRTUAL", vsz_buffer.as_str())
    info_y += row_height
    var io_buffer: str_buffer[64]
    var read_buffer: str_buffer[24]
    var write_buffer: str_buffer[24]
    format.format_bytes(ref_of(read_buffer), details.io_read)
    format.format_bytes(ref_of(write_buffer), details.io_write)
    io_buffer.assign_format(f"#{read_buffer.as_str()} / #{write_buffer.as_str()}")
    info_row(palette, bounds.x, info_y, bounds.width, "DISK IO", io_buffer.as_str())
    info_y += row_height
    draw.text_fitted(
        font.TextSize.xs,
        details.exe.as_str(),
        bounds.x,
        info_y,
        bounds.width,
        palette.dim,
    )

    ## Signal buttons at the bottom.
    let button_y = bounds.y + bounds.height - 30.0
    if button_y > info_y + 10.0:
        var x = bounds.x
        let width = 58.0
        if gui.button(layout.rect(x, button_y, width, 26.0), "TERM") > 0:
            state.pending_signal = 15
            state.pending_pid = details.pid
        x += width + 6.0
        if gui.button(layout.rect(x, button_y, width, 26.0), "KILL") > 0:
            state.pending_signal = 9
            state.pending_pid = details.pid
        x += width + 6.0
        if gui.button(layout.rect(x, button_y, width, 26.0), "STOP") > 0:
            state.pending_signal = 19
            state.pending_pid = details.pid
        x += width + 6.0
        if gui.button(layout.rect(x, button_y, width, 26.0), "CONT") > 0:
            state.pending_signal = 18
            state.pending_pid = details.pid
    let _ = snapshot


function info_row(
    palette: theme.Theme,
    x: float,
    y: float,
    width: float,
    label: str,
    value: str,
) -> void:
    font.draw(font.TextSize.xs, label, x, y, palette.muted)
    draw.text_right(
        font.TextSize.xs,
        value,
        x + width,
        y,
        width - 90.0,
        palette.text,
    )


function draw_wrapped(
    value: str,
    x: float,
    y: float,
    width: float,
    max_lines: int,
    color: rl.Color,
) -> float:
    var offset: ptr_uint = 0
    var line: int = 0
    var current_y = y
    while offset < value.len and line < max_lines:
        let remaining = value[offset..value.len]
        let fits = draw.fit_text(font.TextSize.xs, remaining, width)
        if fits.len == remaining.len:
            font.draw(font.TextSize.xs, remaining, x, current_y, color)
            return current_y + 18.0
        ## Break at the last space inside the fitted prefix.
        var cut = fits.len
        while cut > 0 and remaining.byte_at(cut - 1) != 32:
            cut -= 1
        if cut == 0:
            cut = fits.len
        font.draw(font.TextSize.xs, remaining[0..cut], x, current_y, color)
        while cut < remaining.len and remaining.byte_at(cut) == 32:
            cut += 1
        offset += cut
        current_y += 18.0
        line += 1
    return current_y


function row_at(metrics: Metrics, mouse: rl.Vector2) -> int:
    if not in_rect(metrics.table, mouse):
        return -1
    if mouse.y < metrics.rows_top:
        return -1
    let offset = int<-((mouse.y - metrics.rows_top) / ROW_HEIGHT)
    if offset < 0 or offset >= metrics.visible_rows:
        return -1
    return offset


function in_rect(bounds: rl.Rectangle, point: rl.Vector2) -> bool:
    let inside_x = point.x >= bounds.x and point.x < bounds.x + bounds.width
    let inside_y = point.y >= bounds.y and point.y < bounds.y + bounds.height
    return inside_x and inside_y


function in_range(value: float, start: float, width: float) -> bool:
    return value >= start and value < start + width


function process_state_text(state: ubyte) -> str:
    match state:
        82:
            return "R"
        83:
            return "S"
        68:
            return "D"
        90:
            return "Z"
        84:
            return "T"
        116:
            return "t"
        73:
            return "I"
        88:
            return "X"
        _:
            return "?"


function state_text_for(state: ubyte) -> str:
    match state:
        82:
            return "running"
        83:
            return "sleeping"
        68:
            return "disk sleep"
        90:
            return "zombie"
        84:
            return "stopped"
        116:
            return "tracing"
        73:
            return "idle"
        88:
            return "dead"
        _:
            return "unknown"


function process_state_color(palette: theme.Theme, state: ubyte) -> rl.Color:
    match state:
        82:
            return palette.good
        68:
            return palette.warn
        90:
            return palette.bad
        84 | 116:
            return palette.accent2
        _:
            return palette.muted

## Application shell: sampling clock, input, layout, overlays, and exit.

import config
import data.proc as procs
import data.sample as sample
import std.app as sapp
import std.env as env
import std.input as inp
import std.libc as libc
import std.raygui as gui
import std.raylib as rl
import std.rlgl as rlgl
import std.stdio as io
import std.string as string
import sys
import ui.board as board
import ui.cards as cards
import ui.chrome as chrome
import ui.draw as draw
import ui.font as font
import ui.layout as layout
import ui.procs as procs_ui
import ui.theme as theme
import view

public const VERSION: str = "0.1.0"

public struct App:
    snapshot: sample.Snapshot
    view: view.State
    config: config.Config
    config_path: string.String
    themes: theme.ThemeLibrary
    palette: theme.Theme
    theme_name: string.String
    layout: layout.Layout
    board_state: board.State
    clock: double
    last_sample_clock: double
    sample_interval: double
    frames: int
    samples: int
    last_sample_ms: double
    max_sample_ms: double
    first_sample_ms: double
    slow_samples: int
    started: bool
    gui_theme_name: string.String
    screenshot_frame: int
    screenshot_path: string.String
    screenshot_done: bool
    window_configured: bool
    last_width: int
    last_height: int


extending App:
    public static function create(settings: config.Config, settings_path: str) -> App:
        var themes = theme.ThemeLibrary.create()
        themes.reload()
        var initial_theme = settings.theme.as_str()
        if not themes.has(initial_theme):
            initial_theme = "toptea"
        var app = App(
            snapshot = sample.Snapshot.create(),
            view = view.State.create(),
            config = settings,
            config_path = string.String.from_str(settings_path),
            themes = themes,
            palette = themes.theme_for(initial_theme),
            theme_name = string.String.from_str(initial_theme),
            layout = layout.compute(settings.window_w, settings.window_h),
            board_state = board.State.create(),
            clock = 0.0,
            last_sample_clock = -1000.0,
            sample_interval = settings.interval_ms / 1000.0,
            frames = 0,
            samples = 0,
            last_sample_ms = 0.0,
            max_sample_ms = 0.0,
            first_sample_ms = -1.0,
            slow_samples = 0,
            started = false,
            gui_theme_name = string.String.create(),
            screenshot_frame = libc.parse_int(
                env_or("MT_TOPTEA_SCREENSHOT_FRAME", "0")
            ),
            screenshot_path = string.String.from_str(
                env_or("MT_TOPTEA_SCREENSHOT_PATH", "")
            ),
            screenshot_done = false,
            window_configured = false,
            last_width = settings.window_w,
            last_height = settings.window_h,
        )
        app.view.tree = settings.proc_tree
        app.view.paused = settings.proc_paused
        app.view.show_details = settings.show_details
        app.view.mainboard = settings.mainboard
        app.view.sort = sort_from(settings.proc_sort.as_str())
        app.view.reverse = settings.proc_reverse
        match env.get("MT_TOPTEA_UI_OVERLAY"):
            Option.some as value:
                if value.value.equal("help"):
                    app.view.overlay = view.Overlay.help
                else if value.value.equal("options"):
                    app.view.overlay = view.Overlay.options
                else if value.value.equal("signal"):
                    app.view.overlay = view.Overlay.signal
            Option.none:
                pass
        match env.get("MT_TOPTEA_UI_FILTER"):
            Option.some as value:
                app.view.set_filter(value.value)
            Option.none:
                pass
        match env.get("MT_TOPTEA_UI_TREE"):
            Option.some as value:
                if value.value.equal("1"):
                    app.view.tree = true
            Option.none:
                pass
        match env.get("MT_TOPTEA_UI_MAINBOARD"):
            Option.some as value:
                if value.value.equal("1"):
                    app.view.mainboard = true
            Option.none:
                pass
        app.board_state.yaw = env_float("MT_TOPTEA_UI_BOARD_YAW", app.board_state.yaw)
        app.board_state.pitch = env_float(
            "MT_TOPTEA_UI_BOARD_PITCH", app.board_state.pitch
        )
        app.board_state.distance = env_float(
            "MT_TOPTEA_UI_BOARD_DIST", app.board_state.distance
        )
        return app

    public editable function release() -> void:
        this.snapshot.release()
        this.view.release()
        this.config.release()
        this.config_path.release()
        this.themes.release()
        this.theme_name.release()
        this.gui_theme_name.release()
        this.screenshot_path.release()

    public editable function apply_theme(name: str) -> void:
        this.theme_name.release()
        this.theme_name.assign(name)
        this.palette = this.themes.theme_for(name)
        this.gui_theme_name.clear()

    public editable function step(input: ref[inp.InputSnapshot], dt: double) -> void:
        if not this.started:
            this.started = true
            this.sample_now()
        this.clock += dt
        this.handle_input(input)
        this.consume_pending_signal()

        if this.clock - this.last_sample_clock >= this.sample_interval - 0.0001:
            this.sample_now()
        else if this.view.rows_dirty and not this.view.paused:
            this.view.rebuild(ref_of(this.snapshot))
            this.view.refresh_details(ref_of(this.snapshot))

    editable function sample_now() -> void:
        var interval = this.clock - this.last_sample_clock
        if interval <= 0.05:
            interval = this.sample_interval
        let start = rl.get_time()
        this.snapshot.refresh(interval, not this.view.paused)
        let elapsed = (rl.get_time() - start) * 1000.0
        this.last_sample_ms = elapsed
        this.snapshot.sample_ms = elapsed
        ## The first sample pays the identity cost for every PID and is not a
        ## steady-state budget failure.
        if this.samples > 0:
            if elapsed > this.max_sample_ms:
                this.max_sample_ms = elapsed
            if elapsed > 40.0:
                this.slow_samples += 1
            if this.first_sample_ms < 0.0:
                this.first_sample_ms = 0.0
        else:
            this.first_sample_ms = elapsed
        this.samples += 1
        this.last_sample_clock = this.clock
        if not this.view.paused:
            this.view.rows_dirty = true
            this.view.rebuild(ref_of(this.snapshot))
        this.view.refresh_details(ref_of(this.snapshot))

    editable function handle_input(input: ref[inp.InputSnapshot]) -> void:
        ## Overlays own the keyboard first.
        if input.just_pressed(rl.KeyboardKey.KEY_F1):
            if this.view.overlay == view.Overlay.help:
                this.view.overlay = view.Overlay.none
            else:
                this.view.overlay = view.Overlay.help
            this.view.filter_editing = false
            return
        if input.just_pressed(rl.KeyboardKey.KEY_ESCAPE):
            if this.view.overlay != view.Overlay.none:
                this.view.overlay = view.Overlay.none
            else if this.view.filter_editing:
                this.view.filter_editing = false
            else if this.view.filter().len > 0:
                this.view.clear_filter()
            return
        if this.view.overlay == view.Overlay.help:
            return
        var options_pressed = input.just_pressed(rl.KeyboardKey.KEY_O)
        if input.just_pressed(rl.KeyboardKey.KEY_F2):
            options_pressed = true
        if options_pressed:
            if this.view.overlay == view.Overlay.options:
                this.view.overlay = view.Overlay.none
            else:
                this.view.overlay = view.Overlay.options
            this.view.filter_editing = false
            return
        if this.view.overlay == view.Overlay.options:
            return
        if this.view.overlay == view.Overlay.signal:
            if input.just_pressed(rl.KeyboardKey.KEY_ONE):
                this.request_signal(sys.SIGNAL_TERM)
            else if input.just_pressed(rl.KeyboardKey.KEY_TWO):
                this.request_signal(sys.SIGNAL_KILL)
            else if input.just_pressed(rl.KeyboardKey.KEY_THREE):
                this.request_signal(sys.SIGNAL_INT)
            else if input.just_pressed(rl.KeyboardKey.KEY_FOUR):
                this.request_signal(sys.SIGNAL_HUP)
            else if input.just_pressed(rl.KeyboardKey.KEY_FIVE):
                this.request_signal(sys.SIGNAL_STOP)
            else if input.just_pressed(rl.KeyboardKey.KEY_SIX):
                this.request_signal(sys.SIGNAL_CONT)
            return

        if this.view.filter_editing:
            if input.just_pressed(rl.KeyboardKey.KEY_ENTER):
                this.view.filter_editing = false
            return

        if input.just_pressed(rl.KeyboardKey.KEY_Q):
            sapp.request_exit()
            return
        if input.just_pressed(rl.KeyboardKey.KEY_M):
            this.view.mainboard = not this.view.mainboard
            this.view.filter_editing = false
            this.board_state.idle = 0.0
            return
        if this.view.mainboard:
            if input.just_pressed(rl.KeyboardKey.KEY_N):
                this.snapshot.network.next_interface()
            if input.just_pressed(rl.KeyboardKey.KEY_V):
                this.board_state.reset_view()
            if input.just_pressed(rl.KeyboardKey.KEY_A):
                this.board_state.auto_orbit = not this.board_state.auto_orbit
                this.board_state.idle = 0.0
            if input.just_pressed(rl.KeyboardKey.KEY_LEFT):
                this.board_state.yaw -= 0.08
                this.board_state.idle = 0.0
            else if input.just_pressed(rl.KeyboardKey.KEY_RIGHT):
                this.board_state.yaw += 0.08
                this.board_state.idle = 0.0
            if input.just_pressed(rl.KeyboardKey.KEY_UP):
                this.board_state.pitch += 0.06
                this.board_state.idle = 0.0
            else if input.just_pressed(rl.KeyboardKey.KEY_DOWN):
                this.board_state.pitch -= 0.06
                this.board_state.idle = 0.0
            this.board_state.pitch = clamp_board_pitch(this.board_state.pitch)
            this.handle_board_mouse()
            return
        var filter_pressed = input.just_pressed(rl.KeyboardKey.KEY_SLASH)
        if input.just_pressed(rl.KeyboardKey.KEY_F):
            filter_pressed = true
        if filter_pressed:
            this.view.filter_editing = true
            this.view.filter_focus = true
            return
        if input.just_pressed(rl.KeyboardKey.KEY_T):
            this.view.tree = not this.view.tree
            this.view.rows_dirty = true
        if input.just_pressed(rl.KeyboardKey.KEY_R):
            this.view.reverse = not this.view.reverse
            this.view.rows_dirty = true
        if input.just_pressed(rl.KeyboardKey.KEY_S):
            this.view.set_sort(next_sort(this.view.sort))
        if input.just_pressed(rl.KeyboardKey.KEY_SPACE):
            this.view.paused = not this.view.paused
            if not this.view.paused:
                this.view.rows_dirty = true
        if input.just_pressed(rl.KeyboardKey.KEY_K):
            if this.view.selected_pid > 0:
                this.view.overlay = view.Overlay.signal
        if input.just_pressed(rl.KeyboardKey.KEY_N):
            this.snapshot.network.next_interface()

        let visible = procs_ui.visible_rows_for(
            this.layout.processes, ref_of(this.view)
        )
        if input.just_pressed(rl.KeyboardKey.KEY_UP):
            this.view.move(-1, visible)
            this.view.refresh_details(ref_of(this.snapshot))
        else if input.just_pressed(rl.KeyboardKey.KEY_DOWN):
            this.view.move(1, visible)
            this.view.refresh_details(ref_of(this.snapshot))
        else if input.just_pressed(rl.KeyboardKey.KEY_PAGE_UP):
            this.view.move(-visible, visible)
            this.view.refresh_details(ref_of(this.snapshot))
        else if input.just_pressed(rl.KeyboardKey.KEY_PAGE_DOWN):
            this.view.move(visible, visible)
            this.view.refresh_details(ref_of(this.snapshot))
        else if input.just_pressed(rl.KeyboardKey.KEY_HOME):
            this.view.select_index(0, visible)
            this.view.refresh_details(ref_of(this.snapshot))
        else if input.just_pressed(rl.KeyboardKey.KEY_END):
            this.view.select_index(int<-this.view.rows.len() - 1, visible)
            this.view.refresh_details(ref_of(this.snapshot))

    editable function handle_board_mouse() -> void:
        let mouse = rl.get_mouse_position()
        if not point_in(this.layout.scene, mouse):
            return
        if rl.is_mouse_button_down(rl.MouseButton.MOUSE_BUTTON_LEFT):
            let delta = rl.get_mouse_delta()
            if delta.x != 0.0 or delta.y != 0.0:
                this.board_state.yaw -= delta.x * 0.006
                this.board_state.pitch = clamp_board_pitch(
                    this.board_state.pitch + delta.y * 0.005
                )
                this.board_state.idle = 0.0
        let wheel = rl.get_mouse_wheel_move()
        if wheel != 0.0:
            this.board_state.distance = clamp_board_distance(
                this.board_state.distance - wheel * 2.5
            )

    editable function consume_pending_signal() -> void:
        if this.view.pending_signal < 0:
            return
        let pid = this.view.pending_pid
        let signal = this.view.pending_signal
        this.view.pending_signal = -1
        this.view.pending_pid = 0
        if sys.send_signal(pid, signal):
            var message: str_buffer[96]
            message.assign_format(f"sent signal #{signal} to pid #{pid}")
            this.view.toast_message(message.as_str(), this.clock)
        else:
            var message: str_buffer[96]
            message.assign_format(f"could not signal pid #{pid}")
            this.view.toast_message(message.as_str(), this.clock)

    editable function request_signal(signal: int) -> void:
        this.view.pending_signal = signal
        this.view.pending_pid = this.view.selected_pid
        this.view.overlay = view.Overlay.none

    public editable function draw(frame: sapp.Frame) -> void:
        rl.begin_drawing()
        if not this.window_configured:
            this.window_configured = true
            rl.set_window_min_size(
                config.MIN_WINDOW_W, config.MIN_WINDOW_H
            )
        this.layout = layout.compute(frame.width, frame.height)
        this.last_width = frame.width
        this.last_height = frame.height
        font.ensure()
        if not this.gui_theme_name.as_str().equal(this.theme_name.as_str()):
            apply_gui_theme(this.palette)
            this.gui_theme_name.release()
            this.gui_theme_name.assign(this.theme_name.as_str())

        if this.view.mainboard:
            ## `begin_drawing` does not clear depth.  The 2D dashboard never
            ## needed it; the 3D board does, or it draws against last frame.
            rl.clear_background(theme.color(4, 8, 6, 255))
            board.draw(
                this.palette,
                this.layout.scene,
                frame.width,
                frame.height,
                ref_of(this.snapshot),
                ref_of(this.board_state),
                this.clock,
                float<-frame.dt,
            )
        else:
            rl.draw_rectangle_gradient_v(
                0, 0, frame.width, frame.height, this.palette.bg_top, this.palette.bg
            )
            cards.cpu_card(
                this.palette,
                this.layout.cpu,
                ref_of(this.snapshot),
                this.config.graph_seconds,
            )
            cards.memory_card(
                this.palette, this.layout.memory, ref_of(this.snapshot)
            )
            cards.network_card(
                this.palette,
                this.layout.network,
                ref_of(this.snapshot),
                this.config.graph_seconds,
            )
            cards.disk_card(
                this.palette, this.layout.disks, ref_of(this.snapshot)
            )
            procs_ui.draw(
                this.palette,
                this.layout.processes,
                ref_of(this.snapshot),
                ref_of(this.view),
            )
        chrome.header(
            this.palette,
            this.layout.header,
            ref_of(this.snapshot),
        )
        chrome.footer(
            this.palette,
            this.layout.footer,
            ref_of(this.snapshot),
            ref_of(this.view),
            rl.get_fps(),
            this.clock,
            this.theme_name.as_str(),
            this.config.interval_ms,
        )

        if this.view.overlay == view.Overlay.help:
            chrome.help_overlay(this.palette, frame.width, frame.height)
        if this.view.overlay == view.Overlay.options:
            this.draw_options(frame)
        if this.view.overlay == view.Overlay.signal:
            this.draw_signal_menu(frame)
        if this.view.toast_active(this.clock):
            this.draw_toast(frame)

        this.draw_screenshot(frame)
        rl.end_drawing()
        this.frames += 1
        let _ = frame.dt
        let _ = frame.alpha

    editable function draw_options(frame: sapp.Frame) -> void:
        let bounds = overlay_panel(this.palette, frame, 600.0, 440.0, 0.03)
        font.draw(
            font.TextSize.lg,
            "Options",
            bounds.x + 26.0,
            bounds.y + 20.0,
            this.palette.accent,
        )
        font.draw(
            font.TextSize.xs,
            "Changes apply immediately. Save writes the config file.",
            bounds.x + 26.0,
            bounds.y + 50.0,
            this.palette.dim,
        )
        rl.draw_line_ex(
            rl.Vector2(x = bounds.x + 26.0, y = bounds.y + 72.0),
            rl.Vector2(x = bounds.x + 574.0, y = bounds.y + 72.0),
            1.0,
            this.palette.border,
        )

        var y = bounds.y + 94.0
        font.draw(
            font.TextSize.xs, "THEME", bounds.x + 26.0, y + 5.0, this.palette.muted
        )
        draw.text_center(
            font.TextSize.sm,
            this.theme_name.as_str(),
            bounds.x + 340.0,
            y + 2.0,
            220.0,
            this.palette.text,
        )
        if gui.button(layout.rect(bounds.x + 220.0, y, 70.0, 26.0), "<") > 0:
            var name = this.themes.previous(this.theme_name.as_str())
            this.apply_theme(name.as_str())
            name.release()
        if gui.button(layout.rect(bounds.x + 470.0, y, 70.0, 26.0), ">") > 0:
            var name = this.themes.next(this.theme_name.as_str())
            this.apply_theme(name.as_str())
            name.release()
        y += 42.0

        font.draw(
            font.TextSize.xs, "SAMPLE", bounds.x + 26.0, y + 5.0, this.palette.muted
        )
        var interval_buffer: str_buffer[24]
        interval_buffer.assign_format(f"#{this.config.interval_ms} ms")
        draw.text_center(
            font.TextSize.sm,
            interval_buffer.as_str(),
            bounds.x + 340.0,
            y + 2.0,
            160.0,
            this.palette.text,
        )
        if gui.button(layout.rect(bounds.x + 220.0, y, 70.0, 26.0), "-") > 0:
            this.config.interval_ms = config.clamp_interval(
                this.config.interval_ms - 250
            )
            this.sample_interval = this.config.interval_ms / 1000.0
        if gui.button(layout.rect(bounds.x + 470.0, y, 70.0, 26.0), "+") > 0:
            this.config.interval_ms = config.clamp_interval(
                this.config.interval_ms + 250
            )
            this.sample_interval = this.config.interval_ms / 1000.0
        y += 42.0

        font.draw(
            font.TextSize.xs, "HISTORY", bounds.x + 26.0, y + 5.0, this.palette.muted
        )
        var history_buffer: str_buffer[24]
        history_buffer.assign_format(f"#{this.config.graph_seconds} s")
        draw.text_center(
            font.TextSize.sm,
            history_buffer.as_str(),
            bounds.x + 340.0,
            y + 2.0,
            160.0,
            this.palette.text,
        )
        if gui.button(layout.rect(bounds.x + 220.0, y, 70.0, 26.0), "-") > 0:
            this.config.graph_seconds = config.clamp_graph(
                this.config.graph_seconds - 30
            )
        if gui.button(layout.rect(bounds.x + 470.0, y, 70.0, 26.0), "+") > 0:
            this.config.graph_seconds = config.clamp_graph(
                this.config.graph_seconds + 30
            )
        y += 48.0

        var tree_value = this.view.tree
        if gui.check_box(
            layout.rect(bounds.x + 26.0, y, 24.0, 24.0), "Process tree", tree_value
        ) > 0:
            this.view.tree = tree_value
            this.view.rows_dirty = true
        var details_value = this.view.show_details
        if gui.check_box(
            layout.rect(bounds.x + 300.0, y, 24.0, 24.0), "Inspector", details_value
        ) > 0:
            this.view.show_details = details_value
        y += 34.0
        var paused_value = this.view.paused
        if gui.check_box(
            layout.rect(
                bounds.x + 26.0, y, 24.0, 24.0
            ), "Pause process list", paused_value,
        ) > 0:
            this.view.paused = paused_value
            if not this.view.paused:
                this.view.rows_dirty = true
        var mainboard_value = this.view.mainboard
        if gui.check_box(
            layout.rect(bounds.x + 300.0, y, 24.0, 24.0),
            "3D mainboard",
            mainboard_value,
        ) > 0:
            this.view.mainboard = mainboard_value
            this.view.filter_editing = false
        y += 48.0

        font.draw(
            font.TextSize.xs,
            "Themes are read from TopTea and btop theme directories.",
            bounds.x + 26.0,
            y,
            this.palette.dim,
        )
        y = bounds.y + 440.0 - 44.0
        if gui.button(layout.rect(bounds.x + 26.0, y, 100.0, 28.0), "Save") > 0:
            this.config.theme.release()
            this.config.theme.assign(this.theme_name.as_str())
            this.config.proc_tree = this.view.tree
            this.config.proc_paused = this.view.paused
            this.config.proc_reverse = this.view.reverse
            this.config.show_details = this.view.show_details
            this.config.mainboard = this.view.mainboard
            this.config.proc_sort.release()
            this.config.proc_sort.assign(sort_name(this.view.sort))
            this.config.save(this.config_path.as_str())
            this.view.toast_message("settings saved", this.clock)
        if gui.button(layout.rect(bounds.x + 470.0, y, 100.0, 28.0), "Close") > 0:
            this.view.overlay = view.Overlay.none

    editable function draw_signal_menu(frame: sapp.Frame) -> void:
        let bounds = overlay_panel(this.palette, frame, 420.0, 340.0, 0.04)
        font.draw(
            font.TextSize.lg,
            "Send signal",
            bounds.x + 24.0,
            bounds.y + 20.0,
            this.palette.accent,
        )
        var target: str_buffer[96]
        target.assign_format(f"PID #{this.view.selected_pid}")
        font.draw(
            font.TextSize.sm,
            target.as_str(),
            bounds.x + 24.0,
            bounds.y + 52.0,
            this.palette.muted,
        )
        let signals: array[int, 6] = (
            sys.SIGNAL_TERM,
            sys.SIGNAL_KILL,
            sys.SIGNAL_INT,
            sys.SIGNAL_HUP,
            sys.SIGNAL_STOP,
            sys.SIGNAL_CONT,
        )
        let labels: array[str, 6] = (
            "TERM (15)", "KILL (9)", "INT (2)", "HUP (1)", "STOP (19)", "CONT (18)"
        )
        var index: int = 0
        while index < 6:
            let column = index % 2
            let row = index / 2
            let button = layout.rect(
                bounds.x + 24.0 + column * 190.0,
                bounds.y + 84.0 + row * 46.0,
                170.0,
                32.0,
            )
            if gui.button(button, labels[index]) > 0:
                this.view.pending_signal = signals[index]
                this.view.pending_pid = this.view.selected_pid
                this.view.overlay = view.Overlay.none
            index += 1
        font.draw(
            font.TextSize.xs,
            "Keys 1-6 send the same signals.",
            bounds.x + 24.0,
            bounds.y + bounds.height - 42.0,
            this.palette.dim,
        )
        if gui.button(
            layout.rect(
                bounds.x + bounds.width - 124.0,
                bounds.y + bounds.height - 46.0,
                100.0,
                28.0,
            ),
            "Cancel",
        ) > 0:
            this.view.overlay = view.Overlay.none

    editable function draw_toast(frame: sapp.Frame) -> void:
        let bounds = layout.rect(
            frame.width / 2.0 - 180.0,
            frame.height - 76.0,
            360.0,
            30.0,
        )
        rl.draw_rectangle_rounded(bounds, 0.5, 10, this.palette.panel_alt)
        rl.draw_rectangle_rounded_lines_ex(
            bounds, 0.5, 10, 1.0, this.palette.border_bright
        )
        draw.text_center(
            font.TextSize.xs,
            this.view.toast.as_str(),
            bounds.x + bounds.width / 2.0,
            bounds.y + 8.0,
            bounds.width - 20.0,
            this.palette.text,
        )

    editable function draw_screenshot(frame: sapp.Frame) -> void:
        if this.screenshot_done or this.screenshot_frame <= 0:
            return
        if this.screenshot_path.len() == 0:
            return
        if frame.index != this.screenshot_frame:
            return
        this.screenshot_done = true
        rlgl.draw_render_batch_active()
        let image = rl.load_image_from_screen()
        defer: rl.unload_image(image)
        let _ = rl.export_image(image, this.screenshot_path.as_str())

    public editable function finish(headless_frames: int) -> int:
        let procs = this.snapshot.processes.processes.len()
        var smoke = string.String.create()
        defer: smoke.release()
        smoke.append_format(
            f"toptea smoke frames=#{this.frames} samples=#{this.samples}"
        )
        smoke.append_format(f" procs=#{procs}")
        smoke.append_format(f" first_ms=#{this.first_sample_ms:.2}")
        smoke.append_format(f" sample_ms=#{this.max_sample_ms:.2}")
        smoke.append_format(f" slow=#{this.slow_samples}")
        smoke.append_format(f" theme=#{this.theme_name.as_str()}")
        io.print_line(smoke.as_str())
        if (
            headless_frames == 0
            and this.screenshot_path.len() == 0
            and this.config_path.len() > 0
        ):
            this.config.window_w = config.clamp_window_w(this.last_width)
            this.config.window_h = config.clamp_window_h(this.last_height)
            this.config.save(this.config_path.as_str())
        var verdict = 0
        if procs == 0 and this.samples > 0:
            verdict = 1
        else if this.max_sample_ms > 100.0:
            verdict = 2
        font.release()
        this.release()
        return verdict

## ── std.app callbacks ────────────────────────────────────────────────────

public function latch(snapshot: ref[inp.InputSnapshot], dt: double) -> void:
    sapp.latch_input(snapshot, dt)
    snapshot.set_key(rl.KeyboardKey.KEY_F1, rl.is_key_down(rl.KeyboardKey.KEY_F1))
    snapshot.set_key(rl.KeyboardKey.KEY_F2, rl.is_key_down(rl.KeyboardKey.KEY_F2))
    snapshot.set_key(rl.KeyboardKey.KEY_O, rl.is_key_down(rl.KeyboardKey.KEY_O))
    snapshot.set_key(rl.KeyboardKey.KEY_Q, rl.is_key_down(rl.KeyboardKey.KEY_Q))
    snapshot.set_key(rl.KeyboardKey.KEY_T, rl.is_key_down(rl.KeyboardKey.KEY_T))
    snapshot.set_key(rl.KeyboardKey.KEY_R, rl.is_key_down(rl.KeyboardKey.KEY_R))
    snapshot.set_key(rl.KeyboardKey.KEY_S, rl.is_key_down(rl.KeyboardKey.KEY_S))
    snapshot.set_key(rl.KeyboardKey.KEY_K, rl.is_key_down(rl.KeyboardKey.KEY_K))
    snapshot.set_key(rl.KeyboardKey.KEY_N, rl.is_key_down(rl.KeyboardKey.KEY_N))
    snapshot.set_key(rl.KeyboardKey.KEY_M, rl.is_key_down(rl.KeyboardKey.KEY_M))
    snapshot.set_key(rl.KeyboardKey.KEY_V, rl.is_key_down(rl.KeyboardKey.KEY_V))
    snapshot.set_key(rl.KeyboardKey.KEY_A, rl.is_key_down(rl.KeyboardKey.KEY_A))
    snapshot.set_key(rl.KeyboardKey.KEY_F, rl.is_key_down(rl.KeyboardKey.KEY_F))
    snapshot.set_key(rl.KeyboardKey.KEY_HOME, rl.is_key_down(rl.KeyboardKey.KEY_HOME))
    snapshot.set_key(rl.KeyboardKey.KEY_END, rl.is_key_down(rl.KeyboardKey.KEY_END))
    snapshot.set_key(
        rl.KeyboardKey.KEY_PAGE_UP, rl.is_key_down(rl.KeyboardKey.KEY_PAGE_UP)
    )
    snapshot.set_key(
        rl.KeyboardKey.KEY_PAGE_DOWN, rl.is_key_down(rl.KeyboardKey.KEY_PAGE_DOWN)
    )
    snapshot.set_key(
        rl.KeyboardKey.KEY_SLASH, rl.is_key_down(rl.KeyboardKey.KEY_SLASH)
    )


public function step(
    state: ref[App],
    input: ref[inp.InputSnapshot],
    dt: double,
) -> void:
    state.step(input, dt)


public function draw(state: ref[App], frame: sapp.Frame) -> void:
    state.draw(frame)


public function finish(state: ref[App], headless_frames: int) -> int:
    return state.finish(headless_frames)

## ── helpers ──────────────────────────────────────────────────────────────

function env_or(name: str, fallback: str) -> str:
    match env.get(name):
        Option.some as value:
            if value.value.len > 0:
                return value.value
        Option.none:
            pass
    return fallback


function env_float(name: str, fallback: float) -> float:
    match env.get(name):
        Option.some as value:
            if value.value.len > 0:
                return float<-libc.parse_double(value.value)
        Option.none:
            pass
    return fallback


## Dim the dashboard and draw the centered overlay card.  Options and the
## signal menu share the frame so their chrome cannot drift.
function overlay_panel(
    palette: theme.Theme,
    frame: sapp.Frame,
    width: float,
    height: float,
    radius: float,
) -> rl.Rectangle:
    rl.draw_rectangle(0, 0, frame.width, frame.height, theme.color(0, 0, 0, 180))
    let bounds = layout.rect(
        frame.width / 2.0 - width / 2.0,
        frame.height / 2.0 - height / 2.0,
        width,
        height,
    )
    rl.draw_rectangle_rounded(bounds, radius, 12, palette.panel)
    rl.draw_rectangle_rounded_lines_ex(
        bounds, radius, 12, 1.0, palette.border_bright
    )
    return bounds


function sort_from(name: str) -> procs.ProcSort:
    if name.equal("memory") or name.equal("mem"):
        return procs.ProcSort.memory
    if name.equal("pid"):
        return procs.ProcSort.pid
    if name.equal("name"):
        return procs.ProcSort.name
    if name.equal("user"):
        return procs.ProcSort.user
    if name.equal("threads"):
        return procs.ProcSort.threads
    if name.equal("state"):
        return procs.ProcSort.state
    return procs.ProcSort.cpu


function sort_name(value: procs.ProcSort) -> str:
    return match value:
        procs.ProcSort.cpu: "cpu"
        procs.ProcSort.memory: "mem"
        procs.ProcSort.pid: "pid"
        procs.ProcSort.name: "name"
        procs.ProcSort.user: "user"
        procs.ProcSort.threads: "threads"
        procs.ProcSort.state: "state"


function next_sort(current: procs.ProcSort) -> procs.ProcSort:
    return match current:
        procs.ProcSort.cpu: procs.ProcSort.memory
        procs.ProcSort.memory: procs.ProcSort.pid
        procs.ProcSort.pid: procs.ProcSort.name
        procs.ProcSort.name: procs.ProcSort.user
        procs.ProcSort.user: procs.ProcSort.threads
        procs.ProcSort.threads: procs.ProcSort.state
        procs.ProcSort.state: procs.ProcSort.cpu


function clamp_board_pitch(value: float) -> float:
    if value < 0.12:
        return 0.12
    if value > 1.35:
        return 1.35
    return value


function clamp_board_distance(value: float) -> float:
    if value < 16.0:
        return 16.0
    if value > 48.0:
        return 48.0
    return value


function point_in(bounds: rl.Rectangle, point: rl.Vector2) -> bool:
    let inside_x = point.x >= bounds.x and point.x < bounds.x + bounds.width
    let inside_y = point.y >= bounds.y and point.y < bounds.y + bounds.height
    return inside_x and inside_y


## Raygui style setup must happen after InitWindow; the first draw is the right
## place.  The 16 px Inter face is already registered by `font.ensure`.
function apply_gui_theme(palette: theme.Theme) -> void:
    style_control(gui.Control.DEFAULT, palette)
    style_control(gui.Control.TEXTBOX, palette)
    style_control(gui.Control.BUTTON, palette)
    style_control(gui.Control.CHECKBOX, palette)
    style_control(gui.Control.COMBOBOX, palette)


function style_control(control: gui.Control, palette: theme.Theme) -> void:
    gui.set_style(
        control,
        int<-gui.ControlProperty.BORDER_COLOR_NORMAL,
        rl.color_to_int(palette.border),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BASE_COLOR_NORMAL,
        rl.color_to_int(palette.panel_alt),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.TEXT_COLOR_NORMAL,
        rl.color_to_int(palette.text),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BORDER_COLOR_FOCUSED,
        rl.color_to_int(palette.accent),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BASE_COLOR_FOCUSED,
        rl.color_to_int(palette.panel),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.TEXT_COLOR_FOCUSED,
        rl.color_to_int(palette.text),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BORDER_COLOR_PRESSED,
        rl.color_to_int(palette.border_bright),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BASE_COLOR_PRESSED,
        rl.color_to_int(palette.selection),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.TEXT_COLOR_PRESSED,
        rl.color_to_int(palette.selection_text),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BORDER_COLOR_DISABLED,
        rl.color_to_int(palette.border),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.BASE_COLOR_DISABLED,
        rl.color_to_int(palette.panel),
    )
    gui.set_style(
        control,
        int<-gui.ControlProperty.TEXT_COLOR_DISABLED,
        rl.color_to_int(palette.dim),
    )
    gui.set_style(
        control,
        int<-gui.DefaultProperty.BACKGROUND_COLOR,
        rl.color_to_int(palette.panel),
    )
    gui.set_style(
        control,
        int<-gui.DefaultProperty.LINE_COLOR,
        rl.color_to_int(palette.border),
    )
    gui.set_style(
        control,
        int<-gui.DefaultProperty.TEXT_SIZE,
        16,
    )

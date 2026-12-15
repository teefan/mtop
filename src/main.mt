## TopTea entry point: CLI, window flags, and the `std.app` shell.
##
## Headless smoke: MT_TOPTEA_SMOKE_FRAMES=1800 toptea
## Screenshot:      MT_TOPTEA_SCREENSHOT_FRAME=30 MT_TOPTEA_SCREENSHOT_PATH=/tmp/toptea.png

import app as toptea
import config
import std.app as sapp
import std.env as env
import std.libc as libc
import std.raylib as rl
import std.stdio as io
import std.string as string


function print_usage() -> void:
    io.print_line("TopTea - native Linux system monitor")
    io.print_line("")
    io.print_line("Usage: toptea [options]")
    io.print_line("")
    io.print_line("Options:")
    io.print_line("  --config PATH       configuration file")
    io.print_line("  --no-config         do not load the config file")
    io.print_line("  --theme NAME        start with a theme")
    io.print_line("  --interval MS       sample interval (250..10000)")
    io.print_line("  --hidden            start with the window hidden")
    io.print_line("  --smoke N           run N hidden frames and exit")
    io.print_line("  --screenshot PATH   write a PNG after --screenshot-frame")
    io.print_line("  --screenshot-frame N")
    io.print_line("  -h, --help          show this help")
    io.print_line("  -V, --version       show the version")
    io.print_line("")
    io.print_line("Keys: F1 help, O options, T tree, S sort, R reverse,")
    io.print_line("      Space pause, / filter, K signals, N interface, Q quit.")
    io.print_line("Data comes from /proc and /sys. TopTea is read-only unless a")
    io.print_line("signal is sent from the inspector or the signal menu.")


function main(args: span[str]) -> int:
    var settings = config.Config.defaults()
    var config_path = config.default_path()
    defer: config_path.release()
    var use_config = true
    var hidden = false
    var headless_override = 0
    var theme_override = string.String.create()
    defer: theme_override.release()
    var interval_override = 0
    var screenshot_path = string.String.create()
    defer: screenshot_path.release()
    var screenshot_frame = 0

    var index: ptr_uint = 1
    while index < args.len:
        let arg = unsafe: read(args.data + index)
        if arg.equal("-h") or arg.equal("--help"):
            print_usage()
            return 0
        else if arg.equal("-V") or arg.equal("--version"):
            io.print_line(f"toptea #{toptea.VERSION}")
            return 0
        else if arg.equal("--no-config"):
            use_config = false
        else if arg.equal("--hidden"):
            hidden = true
        else if arg.equal("--config"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --config needs a path")
                return 2
            config_path.release()
            config_path.assign(unsafe: read(args.data + index))
        else if arg.equal("--theme"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --theme needs a name")
                return 2
            theme_override.assign(unsafe: read(args.data + index))
        else if arg.equal("--interval"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --interval needs milliseconds")
                return 2
            interval_override = libc.parse_int(unsafe: read(args.data + index))
        else if arg.equal("--smoke"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --smoke needs a frame count")
                return 2
            headless_override = libc.parse_int(unsafe: read(args.data + index))
            hidden = true
        else if arg.equal("--screenshot"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --screenshot needs a path")
                return 2
            screenshot_path.assign(unsafe: read(args.data + index))
            hidden = true
        else if arg.equal("--screenshot-frame"):
            index += 1
            if index >= args.len:
                io.print_line("toptea: --screenshot-frame needs a number")
                return 2
            screenshot_frame = libc.parse_int(unsafe: read(args.data + index))
        else if arg.len > 1 and arg.byte_at(0) == 45:
            io.print_line(f"toptea: unknown option #{arg}")
            print_usage()
            return 2
        else:
            io.print_line(f"toptea: unexpected argument #{arg}")
            print_usage()
            return 2
        index += 1

    if use_config and config_path.len() > 0:
        settings.load(config_path.as_str())
    if theme_override.len() > 0:
        settings.theme.release()
        settings.theme.assign(theme_override.as_str())
    if interval_override > 0:
        settings.interval_ms = config.clamp_interval(interval_override)

    if screenshot_path.len() > 0:
        let _ = env.set("MT_TOPTEA_SCREENSHOT_PATH", screenshot_path.as_str(), 1)
        var frame_buffer: str_buffer[16]
        frame_buffer.assign_format(f"#{screenshot_frame}")
        let _ = env.set("MT_TOPTEA_SCREENSHOT_FRAME", frame_buffer.as_str(), 1)

    var window_w = settings.window_w
    var window_h = settings.window_h
    match env.get("MT_TOPTEA_WINDOW_W"):
        Option.some as value:
            if value.value.len > 0:
                window_w = libc.parse_int(value.value)
        Option.none:
            pass
    match env.get("MT_TOPTEA_WINDOW_H"):
        Option.some as value:
            if value.value.len > 0:
                window_h = libc.parse_int(value.value)
        Option.none:
            pass
    var app_config = sapp.AppConfig.create(window_w, window_h, "TopTea")
    app_config.env_var = "MT_TOPTEA_SMOKE_FRAMES"
    app_config.fixed_dt = 1.0 / 60.0
    app_config.target_fps = 60
    if headless_override > 0:
        app_config.headless_frames = headless_override
    let headless = app_config.resolve_headless() > 0
    if headless or hidden or screenshot_path.len() > 0:
        rl.set_config_flags(
            rl.ConfigFlags.FLAG_WINDOW_RESIZABLE
            | rl.ConfigFlags.FLAG_WINDOW_HIDDEN
            | rl.ConfigFlags.FLAG_VSYNC_HINT
            | rl.ConfigFlags.FLAG_MSAA_4X_HINT,
        )
    else:
        rl.set_config_flags(
            rl.ConfigFlags.FLAG_WINDOW_RESIZABLE
            | rl.ConfigFlags.FLAG_VSYNC_HINT
            | rl.ConfigFlags.FLAG_MSAA_4X_HINT,
        )
    rl.set_trace_log_level(int<-rl.TraceLogLevel.LOG_WARNING)

    var app = toptea.App.create(settings, config_path.as_str())
    return sapp.run[toptea.App](
        app_config,
        ref_of(app),
        toptea.latch,
        toptea.step,
        toptea.draw,
        toptea.finish,
    )

## Config parsing, clamping, and round trip.

import config
import data.parse as parse
import std.fs as fs
import std.string as string


@[test]
function test_defaults() -> void:
    var settings = config.Config.defaults()
    defer: settings.release()
    expect_eq(settings.theme.as_str(), "toptea")
    expect_eq(settings.interval_ms, 1000)
    expect_eq(settings.graph_seconds, 60)
    expect(settings.proc_reverse)
    expect(not settings.mainboard)
    expect_eq(settings.window_w, 1600)
    expect_eq(settings.window_h, 1000)


@[test]
function test_parse() -> void:
    var settings = config.Config.defaults()
    defer: settings.release()
    settings.consume(
        "# a comment\n"
        + "theme=nord\n"
        + "interval_ms=500\n"
        + "graph_seconds=300\n"
        + "proc_tree=true\n"
        + "proc_sort=memory\n"
        + "proc_reverse=false\n"
        + "show_details=false\n"
        + "mainboard=true\n"
        + "window_w=1280\n"
        + "window_h=800\n"
        + "future_key=kept\n",
    )
    expect_eq(settings.theme.as_str(), "nord")
    expect_eq(settings.interval_ms, 500)
    expect_eq(settings.graph_seconds, 300)
    expect(settings.proc_tree)
    expect_eq(settings.proc_sort.as_str(), "memory")
    expect(not settings.proc_reverse)
    expect(not settings.show_details)
    expect(settings.mainboard)
    expect_eq(settings.window_w, 1280)
    expect_eq(settings.window_h, 800)


@[test]
function test_clamps() -> void:
    expect_eq(config.clamp_interval(1), 250)
    expect_eq(config.clamp_interval(2000), 2000)
    expect_eq(config.clamp_interval(99999), 10000)
    expect_eq(config.clamp_graph(1), 30)
    expect_eq(config.clamp_graph(120), 120)
    expect_eq(config.clamp_graph(5000), 900)
    expect_eq(config.clamp_window_w(100), 1100)
    expect_eq(config.clamp_window_w(1440), 1440)
    expect_eq(config.clamp_window_w(99999), 7680)
    expect_eq(config.clamp_window_h(100), 700)
    expect_eq(config.clamp_window_h(900), 900)
    expect_eq(config.clamp_window_h(99999), 4320)


@[test]
function test_round_trip_keeps_unknown() -> void:
    var file = string.String.create()
    defer: file.release()
    match fs.create_temporary_file_in_system_temp("toptea-config-", ".conf"):
        Result.success as payload:
            file = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "config fixture create failed")
            return
    var settings = config.Config.defaults()
    defer: settings.release()
    settings.consume("future_key=kept\n")
    settings.theme.release()
    settings.theme.assign("gruvbox")
    settings.interval_ms = 750
    settings.mainboard = true
    settings.window_w = 1440
    settings.window_h = 900
    settings.save(file.as_str())

    match fs.read_text(file.as_str()):
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            expect(parse.find(text.as_str(), "future_key=kept").is_some())
            expect(parse.find(text.as_str(), "theme=gruvbox").is_some())
            expect(parse.find(text.as_str(), "interval_ms=750").is_some())
            expect(parse.find(text.as_str(), "mainboard=true").is_some())
            expect(parse.find(text.as_str(), "window_w=1440").is_some())
            expect(parse.find(text.as_str(), "window_h=900").is_some())
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            expect(false, "config file was not written")

    var reloaded = config.Config.defaults()
    defer: reloaded.release()
    reloaded.load(file.as_str())
    expect_eq(reloaded.theme.as_str(), "gruvbox")
    expect_eq(reloaded.interval_ms, 750)
    expect(reloaded.mainboard)
    expect_eq(reloaded.window_w, 1440)
    expect_eq(reloaded.window_h, 900)
    let _ = fs.remove(file.as_str())

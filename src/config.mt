## Persistent settings.
##
## The file is intentionally boring: `key=value`, comments preserved, unknown
## keys preserved.  A newer TopTea must not erase a setting it does not know yet.

import data.parse as parse
import std.env as env
import std.fs as fs
import std.path as path
import std.string as string
import std.vec as vec

public const DEFAULT_INTERVAL_MS: int = 1000
public const DEFAULT_GRAPH_SECONDS: int = 60
public const DEFAULT_WINDOW_W: int = 1600
public const DEFAULT_WINDOW_H: int = 1000
public const MIN_WINDOW_W: int = 1100
public const MIN_WINDOW_H: int = 700
public const MAX_WINDOW_W: int = 7680
public const MAX_WINDOW_H: int = 4320

public struct Entry:
    ## A raw line.  `key` is empty for comments and blank lines.
    key: string.String
    value: string.String

public struct Config:
    theme: string.String
    interval_ms: int
    graph_seconds: int
    proc_tree: bool
    proc_sort: string.String
    proc_reverse: bool
    proc_paused: bool
    show_details: bool
    mainboard: bool
    window_w: int
    window_h: int
    entries: vec.Vec[Entry]


extending Config:
    public static function defaults() -> Config:
        return Config(
            theme = string.String.from_str("toptea"),
            interval_ms = DEFAULT_INTERVAL_MS,
            graph_seconds = DEFAULT_GRAPH_SECONDS,
            proc_tree = false,
            proc_sort = string.String.from_str("cpu"),
            proc_reverse = true,
            proc_paused = false,
            show_details = true,
            mainboard = false,
            window_w = DEFAULT_WINDOW_W,
            window_h = DEFAULT_WINDOW_H,
            entries = vec.Vec[Entry].create(),
        )

    public editable function release() -> void:
        this.theme.release()
        this.proc_sort.release()
        var index: ptr_uint = 0
        while index < this.entries.len():
            match this.entries.at(index):
                Option.some as payload:
                    var entry = payload.value
                    entry.key.release()
                    entry.value.release()
                Option.none:
                    pass
            index += 1
        this.entries.release()

    public editable function load(path_value: str) -> void:
        match fs.read_text(path_value):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return
            Result.success as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str())

    public editable function consume(text: str) -> void:
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value.trim_ascii_whitespace()
                    if line.len == 0 or line.byte_at(0) == 35:
                        this.entries.push(Entry(
                            key = string.String.create(),
                            value = string.String.from_str(line),
                        ))
                        continue
                    match parse.find(line, "="):
                        Option.none:
                            this.entries.push(Entry(
                                key = string.String.create(),
                                value = string.String.from_str(line),
                            ))
                        Option.some as equals:
                            let key = line[0..equals.value].trim_ascii_whitespace()
                            let rest = line[equals.value + 1..line.len]
                            let value = rest.trim_ascii_whitespace()
                            this.apply(key, value)
                            this.entries.push(Entry(
                                key = string.String.from_str(key),
                                value = string.String.from_str(value),
                            ))

    editable function apply(key: str, value: str) -> void:
        if key.equal("theme"):
            this.theme.release()
            this.theme.assign(value)
        else if key.equal("interval_ms"):
            this.interval_ms = clamp_interval(parse.parse_int(value))
        else if key.equal("graph_seconds"):
            this.graph_seconds = clamp_graph(parse.parse_int(value))
        else if key.equal("proc_tree"):
            this.proc_tree = parse_bool(value, false)
        else if key.equal("proc_sort"):
            this.proc_sort.release()
            this.proc_sort.assign(valid_sort(value))
        else if key.equal("proc_reverse"):
            this.proc_reverse = parse_bool(value, true)
        else if key.equal("proc_paused"):
            this.proc_paused = parse_bool(value, false)
        else if key.equal("show_details"):
            this.show_details = parse_bool(value, true)
        else if key.equal("mainboard"):
            this.mainboard = parse_bool(value, false)
        else if key.equal("window_w"):
            this.window_w = clamp_window_w(parse.parse_int(value))
        else if key.equal("window_h"):
            this.window_h = clamp_window_h(parse.parse_int(value))

    ## Write the current settings back.  Every known key is updated in place;
    ## a missing key is appended.  Comments and unknown keys keep their order.
    public editable function save(path_value: str) -> void:
        this.set_entry("theme", this.theme.as_str())
        var interval_buffer: str_buffer[16]
        interval_buffer.assign_format(f"#{this.interval_ms}")
        this.set_entry("interval_ms", interval_buffer.as_str())
        var graph_buffer: str_buffer[16]
        graph_buffer.assign_format(f"#{this.graph_seconds}")
        this.set_entry("graph_seconds", graph_buffer.as_str())
        this.set_entry("proc_tree", bool_text(this.proc_tree))
        this.set_entry("proc_sort", this.proc_sort.as_str())
        this.set_entry("proc_reverse", bool_text(this.proc_reverse))
        this.set_entry("proc_paused", bool_text(this.proc_paused))
        this.set_entry("show_details", bool_text(this.show_details))
        this.set_entry("mainboard", bool_text(this.mainboard))
        var width_buffer: str_buffer[16]
        width_buffer.assign_format(f"#{this.window_w}")
        this.set_entry("window_w", width_buffer.as_str())
        var height_buffer: str_buffer[16]
        height_buffer.assign_format(f"#{this.window_h}")
        this.set_entry("window_h", height_buffer.as_str())

        var output = string.String.with_capacity(512)
        defer: output.release()
        var index: ptr_uint = 0
        while index < this.entries.len():
            match this.entries.at(index):
                Option.some as payload:
                    let entry = payload.value
                    if entry.key.len() == 0:
                        output.append(entry.value.as_str())
                    else:
                        output.append(entry.key.as_str())
                        output.append("=")
                        output.append(entry.value.as_str())
                    output.append("\n")
                Option.none:
                    pass
            index += 1
        let parent = path.dirname(path_value)
        if parent.len > 0:
            match fs.create_directories(parent):
                Result.success:
                    pass
                Result.failure as failure:
                    var create_error = failure.error
                    create_error.release()
        match fs.write_text(path_value, output.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()

    editable function set_entry(key: str, value: str) -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            match this.entries.at(index):
                Option.some as payload:
                    if payload.value.key.as_str().equal(key):
                        let pointer = this.entries.get(index) else:
                            return
                        unsafe:
                            read(pointer).value.release()
                            read(pointer).value = string.String.from_str(value)
                        return
                Option.none:
                    pass
            index += 1
        this.entries.push(Entry(
            key = string.String.from_str(key),
            value = string.String.from_str(value),
        ))


## `$XDG_CONFIG_HOME/toptea/toptea.conf`, then `$HOME/.config/toptea/toptea.conf`.
public function default_path() -> string.String:
    var base = string.String.create()
    var found = false
    match env.get("XDG_CONFIG_HOME"):
        Option.some as value:
            if value.value.len > 0 and value.value.byte_at(0) == 47:
                base.assign(value.value)
                found = true
        Option.none:
            pass
    if not found:
        match env.home():
            Option.some as value:
                base.assign(value.value)
                base.append("/.config")
                found = true
            Option.none:
                pass
    if not found:
        base.release()
        return string.String.create()
    var directory = path.join(base.as_str(), "toptea")
    base.release()
    let file = path.join(directory.as_str(), "toptea.conf")
    directory.release()
    return file


public function clamp_interval(value: int) -> int:
    if value < 250:
        return 250
    if value > 10000:
        return 10000
    return value


public function clamp_graph(value: int) -> int:
    if value < 30:
        return 30
    if value > 900:
        return 900
    return value


public function clamp_window_w(value: int) -> int:
    if value < MIN_WINDOW_W:
        return MIN_WINDOW_W
    if value > MAX_WINDOW_W:
        return MAX_WINDOW_W
    return value


public function clamp_window_h(value: int) -> int:
    if value < MIN_WINDOW_H:
        return MIN_WINDOW_H
    if value > MAX_WINDOW_H:
        return MAX_WINDOW_H
    return value


function parse_bool(value: str, fallback: bool) -> bool:
    if value.equal("true") or value.equal("1") or value.equal("yes"):
        return true
    if value.equal("false") or value.equal("0") or value.equal("no"):
        return false
    return fallback


function bool_text(value: bool) -> str:
    if value:
        return "true"
    return "false"


function valid_sort(value: str) -> str:
    var ok = false
    if value.equal("cpu"):
        ok = true
    if value.equal("mem"):
        ok = true
    if value.equal("memory"):
        ok = true
    if value.equal("pid"):
        ok = true
    if value.equal("name"):
        ok = true
    if value.equal("user"):
        ok = true
    if value.equal("threads"):
        ok = true
    if value.equal("state"):
        ok = true
    if ok:
        return value
    return "cpu"

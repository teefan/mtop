## Host identity, kernel, uptime, and load average.

import data.io as io
import data.parse as parse
import std.string as string

public struct SystemInfo:
    hostname: string.String
    os_name: string.String
    kernel: string.String
    uptime_seconds: ulong
    load1: double
    load5: double
    load15: double
    cpu_model: string.String
    core_count: int
    page_size: ulong


extending SystemInfo:
    public static function empty() -> SystemInfo:
        return SystemInfo(
            hostname = string.String.create(),
            os_name = string.String.create(),
            kernel = string.String.create(),
            uptime_seconds = 0,
            load1 = 0.0,
            load5 = 0.0,
            load15 = 0.0,
            cpu_model = string.String.create(),
            core_count = 1,
            page_size = 4096,
        )

    public editable function release() -> void:
        this.hostname.release()
        this.os_name.release()
        this.kernel.release()
        this.cpu_model.release()

    ## Refresh the fields that can change without a reboot.  Host and CPU model
    ## are static and only read once (when the strings are still empty).
    public editable function refresh(page_size: ulong) -> void:
        this.page_size = page_size
        if this.hostname.len() == 0:
            match io.read_first_line("/proc/sys/kernel/hostname"):
                Option.some as value:
                    this.hostname = value.value
                Option.none:
                    this.hostname.assign("linux")
        if this.kernel.len() == 0:
            match io.read_first_line("/proc/sys/kernel/osrelease"):
                Option.some as value:
                    this.kernel = value.value
                Option.none:
                    this.kernel.assign("unknown")
        if this.os_name.len() == 0:
            match io.read_text("/etc/os-release"):
                Option.some as value:
                    var page = value.value
                    defer: page.release()
                    this.os_name = parse_pretty_name(page.as_str())
                Option.none:
                    this.os_name.assign("Linux")
        if this.cpu_model.len() == 0:
            this.cpu_model = read_cpu_model()
        match io.read_text("/proc/uptime"):
            Option.some as value:
                var page = value.value
                defer: page.release()
                let text = page.as_str()
                match parse.find(text, " "):
                    Option.some as split:
                        this.uptime_seconds = parse.parse_ulong(text[0..split.value])
                    Option.none:
                        this.uptime_seconds = parse.parse_ulong(text)
            Option.none:
                pass
        match io.read_text("/proc/loadavg"):
            Option.some as value:
                var page = value.value
                defer: page.release()
                var words = parse.Words.create(page.as_str())
                match words.next():
                    Option.some as token:
                        this.load1 = parse.parse_double(token.value)
                    Option.none:
                        pass
                match words.next():
                    Option.some as token:
                        this.load5 = parse.parse_double(token.value)
                    Option.none:
                        pass
                match words.next():
                    Option.some as token:
                        this.load15 = parse.parse_double(token.value)
                    Option.none:
                        pass
            Option.none:
                pass


## `PRETTY_NAME="Arch Linux"` -> `Arch Linux`.
function parse_pretty_name(text: str) -> string.String:
    var lines = parse.Lines.create(text)
    while true:
        match lines.next():
            Option.none:
                break
            Option.some as line:
                let value = line.value
                if value.starts_with("PRETTY_NAME="):
                    let body = value[12..value.len]
                    if body.len >= 2 and body.byte_at(0) == 34:
                        return string.String.from_str(body[1..body.len - 1])
                    return string.String.from_str(body)
    return string.String.from_str("Linux")


## The first `model name` line from `/proc/cpuinfo`, or `unknown`.
function read_cpu_model() -> string.String:
    match io.read_text("/proc/cpuinfo"):
        Option.some as value:
            var page = value.value
            defer: page.release()
            var lines = parse.Lines.create(page.as_str())
            while true:
                match lines.next():
                    Option.none:
                        break
                    Option.some as line:
                        let line_text = line.value
                        if (
                            line_text.starts_with("model name")
                            or line_text.starts_with("Hardware")
                        ):
                            match parse.find(line_text, ":"):
                                Option.some as colon:
                                    let rest = line_text[colon.value + 1..line_text.len]
                                    let name = rest.trim_ascii_whitespace()
                                    if name.len > 0:
                                        return string.String.from_str(name)
                                Option.none:
                                    pass
        Option.none:
            pass
    return string.String.from_str("unknown")

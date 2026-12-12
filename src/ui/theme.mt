## Palette, built-in theme, btop `.theme` import, and color helpers.

import data.io as io
import data.parse as parse
import std.env as env
import std.path as path
import std.raylib as rl
import std.string as string
import std.vec as vec

public struct Theme:
    bg: rl.Color
    bg_top: rl.Color
    panel: rl.Color
    panel_alt: rl.Color
    border: rl.Color
    border_bright: rl.Color
    text: rl.Color
    muted: rl.Color
    dim: rl.Color
    accent: rl.Color
    accent2: rl.Color
    selection: rl.Color
    selection_text: rl.Color

    cpu_accent: rl.Color
    mem_accent: rl.Color
    net_accent: rl.Color
    proc_accent: rl.Color
    disk_accent: rl.Color

    cpu_lo: rl.Color
    cpu_mid: rl.Color
    cpu_hi: rl.Color
    mem_used: rl.Color
    mem_available: rl.Color
    mem_cached: rl.Color
    mem_free: rl.Color
    net_down: rl.Color
    net_up: rl.Color
    process_lo: rl.Color
    process_hi: rl.Color
    meter_bg: rl.Color
    good: rl.Color
    warn: rl.Color
    bad: rl.Color

public struct ThemeLibrary:
    names: vec.Vec[string.String]
    paths: vec.Vec[string.String]
    loaded: bool


extending ThemeLibrary:
    public static function create() -> ThemeLibrary:
        return ThemeLibrary(
            names = vec.Vec[string.String].create(),
            paths = vec.Vec[string.String].create(),
            loaded = false,
        )

    public editable function release() -> void:
        release_names(ref_of(this.names))
        release_names(ref_of(this.paths))

    public editable function reload() -> void:
        this.release()
        this.loaded = true
        this.add_builtin("mtop", "")
        var mtop_dir = theme_directory("mtop")
        this.scan_directory(mtop_dir.as_str())
        mtop_dir.release()
        var btop_dir = theme_directory("btop")
        this.scan_directory(btop_dir.as_str())
        btop_dir.release()
        this.scan_directory("/usr/local/share/btop/themes")
        this.scan_directory("/usr/share/btop/themes")

    ## A user theme directory first, then the btop config directory.  The
    ## environment is read once per reload, not once per frame.
    editable function scan_directory(directory_text: str) -> void:
        if directory_text.len == 0:
            return
        var directory = string.String.from_str(directory_text)
        defer: directory.release()
        match io.list_names(directory.as_str()):
            Option.none:
                return
            Option.some as payload:
                var entries = payload.value
                defer: io.release_names(ref_of(entries))
                var index: ptr_uint = 0
                while index < entries.len():
                    match entries.at(index):
                        Option.some as item:
                            let name = item.value.as_str()
                            if name.ends_with(".theme") and name.len > 6:
                                let stem = name[0..name.len - 6]
                                var full = path.join(directory.as_str(), name)
                                this.add_theme(stem, full.as_str())
                                full.release()
                        Option.none:
                            pass
                    index += 1

    editable function add_theme(name: str, file: str) -> void:
        if this.contains(name):
            return
        this.names.push(string.String.from_str(name))
        this.paths.push(string.String.from_str(file))

    editable function add_builtin(name: str, file: str) -> void:
        this.names.push(string.String.from_str(name))
        this.paths.push(string.String.from_str(file))

    public function has(name: str) -> bool:
        return this.contains(name)

    function contains(name: str) -> bool:
        var index: ptr_uint = 0
        while index < this.names.len():
            match this.names.at(index):
                Option.some as item:
                    if item.value.as_str().equal(name):
                        return true
                Option.none:
                    pass
            index += 1
        return false

    public function theme_for(name: str) -> Theme:
        var theme = default_theme()
        if name.equal("mtop"):
            return theme
        var index: ptr_uint = 0
        while index < this.paths.len():
            match this.names.at(index):
                Option.some as item:
                    if item.value.as_str().equal(name):
                        match this.paths.at(index):
                            Option.some as file:
                                if file.value.len() > 0:
                                    load_theme_file(ref_of(theme), file.value.as_str())
                            Option.none:
                                pass
                        return theme
                Option.none:
                    pass
            index += 1
        return theme

    public editable function previous(current: str) -> string.String:
        if this.names.len() == 0:
            return string.String.from_str("mtop")
        var found: int = -1
        var index: ptr_uint = 0
        while index < this.names.len():
            match this.names.at(index):
                Option.some as item:
                    if item.value.as_str().equal(current):
                        found = int<-index
                        break
                Option.none:
                    pass
            index += 1
        var next_index: ptr_uint = 0
        if found >= 0:
            if found == 0:
                next_index = this.names.len() - 1
            else:
                next_index = ptr_uint<-(found - 1)
        match this.names.at(next_index):
            Option.some as item:
                return string.String.from_str(item.value.as_str())
            Option.none:
                pass
        return string.String.from_str("mtop")

    public editable function next(current: str) -> string.String:
        if this.names.len() == 0:
            return string.String.from_str("mtop")
        var found: int = -1
        var index: ptr_uint = 0
        while index < this.names.len():
            match this.names.at(index):
                Option.some as item:
                    if item.value.as_str().equal(current):
                        found = int<-index
                        break
                Option.none:
                    pass
            index += 1
        var next_index: ptr_uint = 0
        if found >= 0:
            next_index = ptr_uint<-(found + 1)
            if next_index >= this.names.len():
                next_index = 0
        match this.names.at(next_index):
            Option.some as item:
                return string.String.from_str(item.value.as_str())
            Option.none:
                pass
        return string.String.from_str("mtop")


## The signature palette: deep green-black, matcha, roasted amber, rose.
public function default_theme() -> Theme:
    return Theme(
        bg = color(9, 13, 11, 255),
        bg_top = color(13, 19, 15, 255),
        panel = color(17, 24, 20, 255),
        panel_alt = color(22, 31, 26, 255),
        border = color(34, 48, 39, 255),
        border_bright = color(54, 75, 61, 255),
        text = color(232, 240, 232, 255),
        muted = color(142, 159, 145, 255),
        dim = color(83, 98, 87, 255),
        accent = color(126, 217, 160, 255),
        accent2 = color(124, 201, 214, 255),
        selection = color(41, 74, 55, 255),
        selection_text = color(240, 248, 240, 255),
        cpu_accent = color(126, 217, 160, 255),
        mem_accent = color(242, 184, 128, 255),
        net_accent = color(124, 201, 214, 255),
        proc_accent = color(229, 138, 154, 255),
        disk_accent = color(188, 181, 126, 255),
        cpu_lo = color(84, 158, 108, 255),
        cpu_mid = color(202, 201, 106, 255),
        cpu_hi = color(229, 138, 154, 255),
        mem_used = color(242, 184, 128, 255),
        mem_available = color(126, 217, 160, 255),
        mem_cached = color(124, 201, 214, 255),
        mem_free = color(83, 98, 87, 255),
        net_down = color(124, 201, 214, 255),
        net_up = color(126, 217, 160, 255),
        process_lo = color(124, 201, 214, 255),
        process_hi = color(242, 184, 128, 255),
        meter_bg = color(28, 39, 32, 255),
        good = color(126, 217, 160, 255),
        warn = color(242, 184, 128, 255),
        bad = color(229, 138, 154, 255),
    )


public function color(r: int, g: int, b: int, a: int) -> rl.Color:
    return rl.Color(
        r = ubyte<-r,
        g = ubyte<-g,
        b = ubyte<-b,
        a = ubyte<-a,
    )


## 0..1 linear blend.
public function mix(left: rl.Color, right: rl.Color, t: float) -> rl.Color:
    var amount = t
    if amount < 0.0:
        amount = 0.0
    if amount > 1.0:
        amount = 1.0
    return rl.Color(
        r = ubyte<-(int<-left.r + int<-((int<-right.r - int<-left.r) * amount)),
        g = ubyte<-(int<-left.g + int<-((int<-right.g - int<-left.g) * amount)),
        b = ubyte<-(int<-left.b + int<-((int<-right.b - int<-left.b) * amount)),
        a = ubyte<-(int<-left.a + int<-((int<-right.a - int<-left.a) * amount)),
    )


## Green below 60 %, amber to 85 %, rose above.
public function heat(theme: Theme, percent: float) -> rl.Color:
    if percent <= 60.0:
        return mix(theme.cpu_lo, theme.cpu_mid, percent / 60.0)
    if percent <= 85.0:
        return mix(theme.cpu_mid, theme.cpu_hi, (percent - 60.0) / 25.0)
    return theme.cpu_hi


public function dimmed(value: rl.Color, alpha: ubyte) -> rl.Color:
    return rl.Color(r = value.r, g = value.g, b = value.b, a = alpha)


public function load_theme_file(theme: ref[Theme], file_path: str) -> void:
    match io.read_text(file_path):
        Option.none:
            return
        Option.some as payload:
            var page = payload.value
            defer: page.release()
            var lines = parse.Lines.create(page.as_str())
            while true:
                match lines.next():
                    Option.none:
                        break
                    Option.some as line:
                        apply_line(theme, line.value)


function apply_line(theme: ref[Theme], line: str) -> void:
    let trimmed = line.trim_ascii_whitespace()
    if trimmed.len == 0 or trimmed.byte_at(0) == 35:
        return
    if not trimmed.starts_with("theme["):
        return
    let close = parse.find(trimmed, "]") else:
        return
    let key = trimmed[6..close]
    let equals = parse.find(trimmed, "=") else:
        return
    var value = trimmed[equals + 1..trimmed.len].trim_ascii_whitespace()
    if value.len >= 2 and value.byte_at(0) == 34 and value.byte_at(value.len - 1) == 34:
        value = value[1..value.len - 1]
    match parse_color(value):
        Option.some as parsed:
            apply_color(theme, key, parsed.value)
        Option.none:
            pass


public function parse_color(text: str) -> Option[rl.Color]:
    let value = text.trim_ascii_whitespace()
    if value.len == 0:
        return Option[rl.Color].none
    if value.byte_at(0) == 35:
        return parse_hex(value)
    var words = parse.Words.create(value)
    var channels = zero[array[int, 4]]
    var count: int = 0
    while count < 4:
        match words.next():
            Option.some as token:
                let token_text = token.value
                if token_text.len == 0:
                    break
                let first = token_text.byte_at(0)
                let numeric = (
                    (first >= 48 and first <= 57)
                    or first == 45
                    or first == 43
                )
                if not numeric:
                    return Option[rl.Color].none
                channels[count] = parse.parse_int(token_text)
            Option.none:
                break
        count += 1
    if count < 3:
        return Option[rl.Color].none
    let alpha = if count >= 4: channels[3] else: 255
    return Option[rl.Color].some(value = color(
        clamp_channel(channels[0]),
        clamp_channel(channels[1]),
        clamp_channel(channels[2]),
        clamp_channel(alpha),
    ))


function parse_hex(value: str) -> Option[rl.Color]:
    let digits = value[1..value.len]
    if digits.len == 3:
        let r = hex_digit(digits.byte_at(0)) else:
            return Option[rl.Color].none
        let g = hex_digit(digits.byte_at(1)) else:
            return Option[rl.Color].none
        let b = hex_digit(digits.byte_at(2)) else:
            return Option[rl.Color].none
        return Option[rl.Color].some(value = color(
            r * 17,
            g * 17,
            b * 17,
            255,
        ))
    if digits.len != 6 and digits.len != 8:
        return Option[rl.Color].none
    let r1 = hex_digit(digits.byte_at(0)) else:
        return Option[rl.Color].none
    let r2 = hex_digit(digits.byte_at(1)) else:
        return Option[rl.Color].none
    let g1 = hex_digit(digits.byte_at(2)) else:
        return Option[rl.Color].none
    let g2 = hex_digit(digits.byte_at(3)) else:
        return Option[rl.Color].none
    let b1 = hex_digit(digits.byte_at(4)) else:
        return Option[rl.Color].none
    let b2 = hex_digit(digits.byte_at(5)) else:
        return Option[rl.Color].none
    var alpha = 255
    if digits.len == 8:
        let a1 = hex_digit(digits.byte_at(6)) else:
            return Option[rl.Color].none
        let a2 = hex_digit(digits.byte_at(7)) else:
            return Option[rl.Color].none
        alpha = a1 * 16 + a2
    return Option[rl.Color].some(value = color(
        r1 * 16 + r2,
        g1 * 16 + g2,
        b1 * 16 + b2,
        alpha,
    ))


function hex_digit(value: ubyte) -> Option[int]:
    if value >= 48 and value <= 57:
        return Option[int].some(value = int<-(value - 48))
    if value >= 65 and value <= 70:
        return Option[int].some(value = int<-(value - 55))
    if value >= 97 and value <= 102:
        return Option[int].some(value = int<-(value - 87))
    return Option[int].none


function clamp_channel(value: int) -> int:
    if value < 0:
        return 0
    if value > 255:
        return 255
    return value


function apply_color(theme: ref[Theme], key: str, value: rl.Color) -> void:
    if key.equal("main_bg"):
        theme.bg = value
        theme.bg_top = mix(value, color(255, 255, 255, 255), 0.03)
    else if key.equal("main_fg"):
        theme.text = value
    else if key.equal("title"):
        theme.accent = value
    else if key.equal("hi_fg"):
        theme.accent2 = value
    else if key.equal("selected_bg"):
        theme.selection = value
    else if key.equal("selected_fg"):
        theme.selection_text = value
    else if key.equal("inactive_fg"):
        theme.muted = value
    else if key.equal("div_line"):
        theme.border = value
        theme.border_bright = mix(value, theme.text, 0.28)
    else if key.equal("meter_bg"):
        theme.meter_bg = value
    else if key.equal("cpu_box"):
        theme.cpu_accent = value
    else if key.equal("mem_box"):
        theme.mem_accent = value
    else if key.equal("net_box"):
        theme.net_accent = value
    else if key.equal("proc_box"):
        theme.proc_accent = value
    else if key.equal("cpu_start"):
        theme.cpu_lo = value
    else if key.equal("cpu_mid"):
        theme.cpu_mid = value
    else if key.equal("cpu_end"):
        theme.cpu_hi = value
    else if key.equal("temp_start"):
        theme.warn = value
    else if key.equal("temp_end"):
        theme.bad = value
    else if key.equal("used_start"):
        theme.mem_used = value
    else if key.equal("available_start"):
        theme.mem_available = value
        theme.good = value
    else if key.equal("cached_start"):
        theme.mem_cached = value
    else if key.equal("free_start"):
        theme.mem_free = value
    else if key.equal("download_start"):
        theme.net_down = value
    else if key.equal("upload_start"):
        theme.net_up = value
    else if key.equal("process_start"):
        theme.process_lo = value
    else if key.equal("process_end"):
        theme.process_hi = value


function theme_directory(kind: str) -> string.String:
    var base = string.String.create()
    var found = false
    match env.get("XDG_CONFIG_HOME"):
        Option.some as value:
            if value.value.len > 0 and value.value.byte_at(0) == 47:
                base.assign(value.value)
                base.append("/")
                base.append(kind)
                base.append("/themes")
                found = true
        Option.none:
            pass
    if not found:
        match env.home():
            Option.some as value:
                base.assign(value.value)
                base.append("/.config/")
                base.append(kind)
                base.append("/themes")
            Option.none:
                pass
    return base


function release_names(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        match values.at(index):
            Option.some as payload:
                var name = payload.value
                name.release()
            Option.none:
                pass
        index += 1
    values.release()

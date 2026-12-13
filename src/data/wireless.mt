## Wi-Fi link quality from `/proc/net/wireless`.
##
## The file is world-readable and cheap.  No `iw` child is spawned; the bitrate
## is not part of this interface, so the card shows signal and activity only.

import data.io as io
import data.parse as parse
import std.string as string

public struct WirelessState:
    present: bool
    name: string.String
    quality: int
    level_dbm: int
    noise_dbm: int


extending WirelessState:
    public static function create() -> WirelessState:
        return WirelessState(
            present = false,
            name = string.String.create(),
            quality = 0,
            level_dbm = 0,
            noise_dbm = 0,
        )

    public editable function release() -> void:
        this.name.release()

    public editable function refresh() -> void:
        match io.read_text("/proc/net/wireless"):
            Option.none:
                this.present = false
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str())

    public editable function consume(text: str) -> void:
        this.present = false
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    match parse.find(line, ":"):
                        Option.none:
                            pass
                        Option.some as colon:
                            let name = line[0..colon.value].trim_ascii_whitespace()
                            if name.len == 0:
                                continue
                            var words = parse.Words.create(
                                line[colon.value + 1..line.len]
                            )
                            let _ = words.next()
                            match words.next():
                                Option.none:
                                    continue
                                Option.some as quality_token:
                                    let quality = parse.parse_int(
                                        quality_token.value
                                    )
                                    match words.next():
                                        Option.none:
                                            continue
                                        Option.some as level_token:
                                            let level_dbm = parse.parse_int(
                                                level_token.value
                                            )
                                            match words.next():
                                                Option.none:
                                                    continue
                                                Option.some as noise_token:
                                                    this.name.release()
                                                    this.name.assign(name)
                                                    this.quality = quality
                                                    this.level_dbm = level_dbm
                                                    this.noise_dbm = (
                                                        parse.parse_int(
                                                            noise_token.value
                                                        )
                                                    )
                                                    this.present = true

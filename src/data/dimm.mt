## DIMM inventory from the udev DMI database.
##
## The SMBIOS table itself is root-only.  udev exports the same
## `MEMORY_DEVICE_*` properties into `/run/udev/data/+dmi:id`, which is
## world-readable, so TopTea can show the real slot count and module sizes
## without privilege.  When the record is absent the inventory stays unknown
## and the board keeps its four-slot schematic.

import data.io as io
import data.parse as parse
import std.string as string
import std.vec as vec

public const MAX_DIMMS: int = 8

const DMI_DEVICE_PREFIX: str = "E:MEMORY_DEVICE_"

public struct Dimm:
    size: ulong
    locator: string.String
    kind: string.String
    speed_mts: int

public struct Inventory:
    known: bool
    slots: int
    dimms: vec.Vec[Dimm]
    probed: bool


extending Inventory:
    public static function create() -> Inventory:
        return Inventory(
            known = false,
            slots = 0,
            dimms = vec.Vec[Dimm].create(),
            probed = false,
        )

    public editable function release() -> void:
        this.release_dimms()

    ## Read the world-readable udev record once.  A missing record is not an
    ## error: non-udev systems simply keep the schematic fallback.
    public editable function ensure() -> void:
        if this.probed:
            return
        this.probed = true
        match io.read_text("/run/udev/data/+dmi:id"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume_udev(page.as_str())

    ## Parse the `E:` property lines.  Exposed so a synthetic fixture can pin
    ## populated and empty slots without touching the machine.
    public editable function consume_udev(text: str) -> void:
        this.release_dimms()
        var declared: int = 0
        var highest: int = -1
        var lines = parse.Lines.create(text)
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    if line.starts_with("E:MEMORY_ARRAY_NUM_DEVICES="):
                        match parse.find(line, "="):
                            Option.some as equals:
                                declared = parse.parse_int(
                                    line[equals.value + 1..line.len]
                                )
                            Option.none:
                                pass
                    else if line.starts_with(DMI_DEVICE_PREFIX):
                        highest = this.consume_device_line(line)
            if highest > -1 and highest + 1 > declared:
                declared = highest + 1
        if declared > MAX_DIMMS:
            declared = MAX_DIMMS
        if declared < 0:
            declared = 0
        this.slots = declared
        while this.dimms.len() < ptr_uint<-declared:
            this.dimms.push(empty_dimm())
        this.known = this.slots > 0

    ## Returns the device index so the caller can grow the slot count even on
    ## a record without `MEMORY_ARRAY_NUM_DEVICES`.
    editable function consume_device_line(line: str) -> int:
        var position: ptr_uint = DMI_DEVICE_PREFIX.len
        var index: int = 0
        while position < line.len:
            let value_byte = line.byte_at(position)
            if value_byte < 48 or value_byte > 57:
                break
            index = index * 10 + int<-(value_byte - 48)
            position += 1
        if position >= line.len or line.byte_at(position) != '_':
            return -1
        if index >= MAX_DIMMS:
            return -1
        let key_value = line[position + 1..line.len]
        match parse.find(key_value, "="):
            Option.none:
                return index
            Option.some as equals:
                let key = key_value[0..equals.value]
                let value = key_value[equals.value + 1..key_value.len]
                this.ensure_slot(index)
                let pointer = this.dimms.get(ptr_uint<-index) else:
                    return index
                var dimm = unsafe: read(pointer)
                if key.equal("SIZE"):
                    dimm.size = parse.parse_ulong(value)
                else if key.equal("LOCATOR"):
                    dimm.locator.release()
                    dimm.locator.assign(value)
                else if key.equal("TYPE"):
                    dimm.kind.release()
                    dimm.kind.assign(value)
                else if key.equal("SPEED_MTS"):
                    dimm.speed_mts = parse.parse_int(value)
                unsafe:
                    read(pointer) = dimm
        return index

    editable function ensure_slot(index: int) -> void:
        while this.dimms.len() <= ptr_uint<-index:
            this.dimms.push(empty_dimm())

    public function populated_count() -> int:
        var count: int = 0
        var index: ptr_uint = 0
        while index < this.dimms.len():
            match this.dimms.at(index):
                Option.some as payload:
                    if payload.value.size > 0:
                        count += 1
                Option.none:
                    pass
            index += 1
        return count

    editable function release_dimms() -> void:
        var index: ptr_uint = 0
        while index < this.dimms.len():
            match this.dimms.at(index):
                Option.some as payload:
                    var dimm = payload.value
                    dimm.locator.release()
                    dimm.kind.release()
                Option.none:
                    pass
            index += 1
        this.dimms.release()
        this.known = false
        this.slots = 0


function empty_dimm() -> Dimm:
    return Dimm(
        size = 0,
        locator = string.String.create(),
        kind = string.String.create(),
        speed_mts = 0,
    )

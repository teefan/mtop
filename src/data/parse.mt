## Byte-level scanners shared by every `/proc` and `/sys` parser.
##
## Everything returns borrowed views into the caller's buffer.  No parser
## allocates unless it deliberately creates an owned `String`.

import std.string as string

public struct Lines:
    text: str
    offset: ptr_uint


extending Lines:
    public static function create(text: str) -> Lines:
        return Lines(text = text, offset = 0)

    ## Next line without its `\n`.  A trailing `\r` is also stripped, which
    ## makes the same parser usable on files copied from another OS.
    public editable function next() -> Option[str]:
        if this.offset >= this.text.len:
            return Option[str].none
        let start = this.offset
        var stop = start
        while stop < this.text.len and this.text.byte_at(stop) != 10:
            stop += 1
        this.offset = if stop < this.text.len: stop + 1 else: this.text.len
        var end = stop
        if end > start and this.text.byte_at(end - 1) == 13:
            end -= 1
        return Option[str].some(value = this.text[start..end])

public struct Words:
    text: str
    offset: ptr_uint


extending Words:
    public static function create(text: str) -> Words:
        return Words(text = text, offset = 0)

    ## Next space/tab-separated token.  Newlines are ordinary separators, so
    ## this also works on one-line synthetic fixtures.
    public editable function next() -> Option[str]:
        while this.offset < this.text.len:
            let value_byte = this.text.byte_at(this.offset)
            if value_byte != 32 and value_byte != 9 and value_byte != 10:
                break
            this.offset += 1
        if this.offset >= this.text.len:
            return Option[str].none
        let start = this.offset
        var stop = start
        while stop < this.text.len:
            let value_byte = this.text.byte_at(stop)
            if value_byte == 32 or value_byte == 9 or value_byte == 10:
                break
            stop += 1
        this.offset = stop
        return Option[str].some(value = this.text[start..stop])


## Find `needle` in `text`, returning its byte offset.
public function find(text: str, needle: str) -> Option[ptr_uint]:
    if needle.len == 0 or needle.len > text.len:
        return Option[ptr_uint].none
    var index: ptr_uint = 0
    while index + needle.len <= text.len:
        if text.starts_with_at(index, needle):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


## True when `text` starts with `prefix` and the remainder starts with one of
## the separators a `/proc` key uses (`:`, space, tab).
public function is_key(text: str, prefix: str) -> bool:
    if not text.starts_with(prefix):
        return false
    if text.len == prefix.len:
        return true
    let value_byte = text.byte_at(prefix.len)
    return value_byte == ':' or value_byte == 32 or value_byte == 9


## First decimal integer after `offset`, ignoring leading non-digits.  Returns
## 0 when there is no digit; callers that need to distinguish absence test
## `has_digits`.
public function number_after(text: str, offset: ptr_uint) -> ulong:
    var index = offset
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte >= 48 and value_byte <= 57:
            break
        index += 1
    var result: ulong = 0
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte < 48 or value_byte > 57:
            break
        result = result * 10 + ulong<-(value_byte - 48)
        index += 1
    return result


public function has_digit(text: str) -> bool:
    var index: ptr_uint = 0
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte >= 48 and value_byte <= 57:
            return true
        index += 1
    return false


public function parse_ulong(text: str) -> ulong:
    return number_after(text, 0)


## Signed decimal parse with an optional leading `-` or `+`.
public function parse_int(text: str) -> int:
    var index: ptr_uint = 0
    var negative = false
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte == 32 or value_byte == 9:
            index += 1
        else:
            break
    if index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte == '-':
            negative = true
            index += 1
        else if value_byte == '+':
            index += 1
    var result: long = 0
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte < 48 or value_byte > 57:
            break
        result = result * 10 + long<-(value_byte - 48)
        index += 1
    if negative:
        result = -result
    return int<-result


## Decimal float parse: sign, digits, optional fraction, optional exponent.
## This is intentionally smaller than `strtod`; every value MTop parses is a
## simple kernel/`nvidia-smi` number, never a locale-formatted one.
public function parse_double(text: str) -> double:
    var index: ptr_uint = 0
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte == 32 or value_byte == 9:
            index += 1
        else:
            break
    var negative = false
    if index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte == '-':
            negative = true
            index += 1
        else if value_byte == '+':
            index += 1
    var value: double = 0.0
    while index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte < 48 or value_byte > 57:
            break
        value = value * 10.0 + (value_byte - 48)
        index += 1
    if index < text.len and text.byte_at(index) == '.':
        index += 1
        var scale: double = 0.1
        while index < text.len:
            let value_byte = text.byte_at(index)
            if value_byte < 48 or value_byte > 57:
                break
            value += (value_byte - 48) * scale
            scale *= 0.1
            index += 1
    if index < text.len:
        let value_byte = text.byte_at(index)
        if value_byte == 'e' or value_byte == 'E':
            index += 1
            var exponent_negative = false
            if index < text.len:
                let sign_byte = text.byte_at(index)
                if sign_byte == '-':
                    exponent_negative = true
                    index += 1
                else if sign_byte == '+':
                    index += 1
            var exponent: int = 0
            while index < text.len:
                let digit = text.byte_at(index)
                if digit < 48 or digit > 57:
                    break
                exponent = exponent * 10 + int<-(digit - 48)
                index += 1
            var factor: double = 1.0
            var step: int = 0
            while step < exponent:
                factor *= 10.0
                step += 1
            if exponent_negative:
                value /= factor
            else:
                value *= factor
    if negative:
        return -value
    return value


## `Key: 123 kB` -> 123.  The unit is not applied here.
public function key_value(text: str, key: str) -> ulong:
    if not text.starts_with(key):
        return 0
    return number_after(text, key.len)


## Decode a `\040`-style octal escape used by `/proc/mounts` for spaces.
## The caller owns the returned string and must release it.
public function unescape_mount(text: str) -> string.String:
    var result = string.String.with_capacity(text.len)
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 92 and index + 3 < text.len:
            let a = text.byte_at(index + 1)
            let b = text.byte_at(index + 2)
            let c = text.byte_at(index + 3)
            let octal = (
                a >= 48 and a <= 55 and b >= 48 and b <= 55 and c >= 48 and c <= 55
            )
            if octal:
                let value = ubyte<-(
                    (int<-(a - 48) * 64) + (int<-(b - 48) * 8) + int<-(c - 48)
                )
                result.push_byte(value)
                index += 4
                continue
        result.push_byte(text.byte_at(index))
        index += 1
    return result


## Last occurrence of a byte.  `/proc/<pid>/stat` needs the final `)` because
## the command name inside the parentheses may itself contain parentheses.
public function rfind_byte(text: str, needle: ubyte) -> Option[ptr_uint]:
    if text.len == 0:
        return Option[ptr_uint].none
    var index = text.len
    while index > 0:
        index -= 1
        if text.byte_at(index) == needle:
            return Option[ptr_uint].some(value = index)
    return Option[ptr_uint].none

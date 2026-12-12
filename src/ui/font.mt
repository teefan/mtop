## Real TTF text at exact UI sizes.
##
## Raygui's built-in font is a 10-pixel ASCII bitmap.  MTop loads Inter at every
## size it draws (12/14/16/24/32) so labels and table rows stay crisp, and
## registers the 16-pixel regular face with Raygui so widgets use the same
## face.

import std.env as env
import std.raygui as gui
import std.raylib as rl
import std.string as string

public enum TextSize: int
    xs = 0
    sm = 1
    md = 2
    lg = 3
    xl = 4

const SIZE_COUNT: int = 5
const CODEPOINT_CAPACITY: int = 512

const SYSTEM_FONTS: array[str, 3] = array[str, 3](
    "/usr/share/fonts/inter/InterVariable.ttf",
    "/usr/share/fonts/TTF/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
)


struct FontSet:
    fonts: array[rl.Font, SIZE_COUNT]
    valid: array[bool, SIZE_COUNT]
    ready: bool

var font_set: FontSet


function pixel_size(size: TextSize) -> int:
    match size:
        TextSize.xs:
            return 12
        TextSize.sm:
            return 14
        TextSize.md:
            return 16
        TextSize.lg:
            return 24
        TextSize.xl:
            return 32


function fill_codepoints(codepoints: ref[array[int, CODEPOINT_CAPACITY]]) -> int:
    var count: int = 0
    var value: int = 32
    while value <= 126:
        read(codepoints)[count] = value
        count += 1
        value += 1
    value = 160
    while value <= 383:
        read(codepoints)[count] = value
        count += 1
        value += 1
    value = 7840
    while value <= 7929:
        read(codepoints)[count] = value
        count += 1
        value += 1
    ## arrows, bullets, degree, ellipsis, middle dot, multiplication.
    value = 0x2013
    while value <= 0x2026:
        read(codepoints)[count] = value
        count += 1
        value += 1
    let extras: array[int, 10] = (
        0x00B0, 0x00B7, 0x2190, 0x2191, 0x2192, 0x2193, 0x25B2, 0x25BC, 0x2713, 0x00D7
    )
    var extra: ptr_uint = 0
    while extra < extras.as_span().len and count < CODEPOINT_CAPACITY:
        read(codepoints)[count] = extras[extra]
        count += 1
        extra += 1
    return count


function try_load(
    size: TextSize,
    file_path: str,
    codepoints: ptr[int],
    count: int,
) -> bool:
    let index = int<-size
    if font_set.valid[index]:
        return true
    let pixels = pixel_size(size)
    let candidate = rl.load_font_ex(file_path, pixels, codepoints, count)
    if candidate.baseSize != pixels or candidate.glyphCount <= 0:
        return false
    rl.set_texture_filter(
        candidate.texture, rl.TextureFilter.TEXTURE_FILTER_BILINEAR
    )
    font_set.fonts[index] = candidate
    font_set.valid[index] = true
    if size == TextSize.md:
        gui.set_font(candidate)
        gui.set_style(
            gui.Control.DEFAULT, int<-gui.DefaultProperty.TEXT_SIZE, pixels
        )
    return true


## Load the faces once, after `InitWindow`.  A missing TTF is not fatal; text
## falls back to Raylib's ASCII bitmap font.
public function ensure() -> void:
    if font_set.ready:
        return
    font_set.ready = true
    var codepoints = zero[array[int, CODEPOINT_CAPACITY]]
    let count = fill_codepoints(ref_of(codepoints))
    let codepoint_ptr = ptr_of(codepoints[0])

    var index: ptr_uint = 0
    while index < 5:
        let size = match index:
            0: TextSize.xs
            1: TextSize.sm
            2: TextSize.md
            3: TextSize.lg
            _: TextSize.xl
        var loaded = false

        match env.get("MTOP_FONT"):
            Option.some as value:
                if value.value.len > 0:
                    loaded = try_load(size, value.value, codepoint_ptr, count)
            Option.none:
                pass

        if not loaded:
            match env.home():
                Option.some as value:
                    var path = string.String.create()
                    defer: path.release()
                    path.assign(value.value)
                    if size == TextSize.lg or size == TextSize.xl:
                        path.append("/.local/share/fonts/Inter/Inter-SemiBold.ttf")
                    else:
                        path.append("/.local/share/fonts/Inter/Inter-Regular.ttf")
                    loaded = try_load(size, path.as_str(), codepoint_ptr, count)
                Option.none:
                    pass

        if not loaded:
            var candidate: ptr_uint = 0
            while candidate < SYSTEM_FONTS.as_span().len:
                if try_load(size, SYSTEM_FONTS[candidate], codepoint_ptr, count):
                    break
                candidate += 1
        index += 1


public function loaded(size: TextSize) -> bool:
    return font_set.valid[int<-size]


public function release() -> void:
    var index: ptr_uint = 0
    while index < 5:
        if font_set.valid[index]:
            rl.unload_font(font_set.fonts[index])
        index += 1
    gui.set_font(rl.get_font_default())
    font_set = FontSet(
        fonts = zero[array[rl.Font, SIZE_COUNT]],
        valid = zero[array[bool, SIZE_COUNT]],
        ready = false,
    )


## Draw.  The fallback path keeps one `?` per non-ASCII code point rather than
## crashing on the bitmap font's glyph table.
public function draw(
    size: TextSize,
    value: str,
    x: float,
    y: float,
    value_color: rl.Color,
) -> void:
    let index = int<-size
    if font_set.valid[index]:
        rl.draw_text_ex(
            font_set.fonts[index],
            value,
            rl.Vector2(x = x, y = y),
            float<-pixel_size(size),
            1.0,
            value_color,
        )
        return
    rl.draw_text("?", int<-x, int<-y, pixel_size(size), value_color)


public function measure(size: TextSize, value: str) -> float:
    let index = int<-size
    if font_set.valid[index]:
        return rl.measure_text_ex(
            font_set.fonts[index], value, float<-pixel_size(size), 1.0
        ).x
    return rl.measure_text(value, pixel_size(size))


public function line_height(size: TextSize) -> float:
    return pixel_size(size) + 4.0


public function baseline(size: TextSize) -> float:
    return pixel_size(size)

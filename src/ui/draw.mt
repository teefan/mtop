## Shared immediate-mode drawing: cards, text fitting, meters, graphs.

import history as hist
import std.raylib as rl
import std.str as text
import ui.font as font
import ui.layout as layout
import ui.theme as theme

public const CARD_RADIUS: float = 0.02


## Panel with a rounded frame and a title row.  Returns the usable content box.
public function card(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    title: str,
    accent: rl.Color,
) -> rl.Rectangle:
    let shadow = layout.rect(
        bounds.x + 1.0, bounds.y + 2.0, bounds.width, bounds.height
    )
    rl.draw_rectangle_rounded(shadow, CARD_RADIUS, 10, theme.color(5, 7, 6, 120))
    rl.draw_rectangle_rounded(bounds, CARD_RADIUS, 10, palette.panel)
    rl.draw_rectangle_rounded_lines_ex(bounds, CARD_RADIUS, 10, 1.0, palette.border)
    ## A 2 px accent tick before the title, then a hairline under the title.
    rl.draw_rectangle_rec(
        layout.rect(bounds.x + 16.0, bounds.y + 17.0, 3.0, 11.0), accent
    )
    font.draw(font.TextSize.xs, title, bounds.x + 26.0, bounds.y + 15.0, palette.muted)
    rl.draw_line_ex(
        rl.Vector2(x = bounds.x + 16.0, y = bounds.y + 36.0),
        rl.Vector2(x = layout.right(bounds) - 16.0, y = bounds.y + 36.0),
        1.0,
        palette.border,
    )
    return layout.rect(
        bounds.x + 16.0,
        bounds.y + 44.0,
        bounds.width - 32.0,
        bounds.height - 58.0,
    )


## Right-aligned text inside `max_width`.
public function text_right(
    size: font.TextSize,
    value: str,
    right_x: float,
    y: float,
    max_width: float,
    value_color: rl.Color,
) -> void:
    let printable = fit_text(size, value, max_width)
    let width = font.measure(size, printable)
    font.draw(size, printable, right_x - width, y, value_color)


public function text_center(
    size: font.TextSize,
    value: str,
    center_x: float,
    y: float,
    max_width: float,
    value_color: rl.Color,
) -> void:
    let printable = fit_text(size, value, max_width)
    let width = font.measure(size, printable)
    font.draw(size, printable, center_x - width / 2.0, y, value_color)


## Draw `value`, clipped to `max_width`, with an ellipsis when it was cut.
public function text_fitted(
    size: font.TextSize,
    value: str,
    x: float,
    y: float,
    max_width: float,
    value_color: rl.Color,
) -> void:
    let printable = fit_text(size, value, max_width)
    font.draw(size, printable, x, y, value_color)
    if printable.len < value.len:
        let width = font.measure(size, printable)
        font.draw(size, "…", x + width + 1.0, y, value_color)


## Longest UTF-8 prefix of `value` that fits in `max_width`.
public function fit_text(size: font.TextSize, value: str, max_width: float) -> str:
    if value.len == 0 or max_width <= 0.0:
        return value[0..0]
    if font.measure(size, value) <= max_width:
        return value
    var low: ptr_uint = 0
    var high = value.len
    while low < high:
        var mid = (low + high + 1) / 2
        if mid < value.len:
            while mid > 0 and mid < value.len and text.utf8_continuation_byte(
                value.byte_at(mid)
            ):
                mid -= 1
        if mid <= low:
            break
        if font.measure(size, value[0..mid]) <= max_width:
            low = mid
        else:
            high = mid - 1
    return value[0..low]


## Rounded progress meter.  `fraction` is clamped to 0..1.
public function meter(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    fraction: float,
    fill: rl.Color,
) -> void:
    var amount = fraction
    if amount < 0.0:
        amount = 0.0
    if amount > 1.0:
        amount = 1.0
    rl.draw_rectangle_rounded(bounds, 0.5, 8, palette.meter_bg)
    if amount <= 0.0:
        return
    var fill_width = bounds.width * amount
    if fill_width < 2.0:
        fill_width = 2.0
    let filled = layout.rect(bounds.x, bounds.y, fill_width, bounds.height)
    rl.draw_rectangle_rounded(filled, 0.5, 8, fill)


## A vertical gradient area graph aligned to the right edge.
##
## `columns` is the pixel width.  Missing history leaves the left side empty,
## which reads as "the session just started" instead of a false flat line.
public function area_graph(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    samples: ref[hist.History],
    maximum: float,
    low: rl.Color,
    high: rl.Color,
    columns: int,
    limit: int = 0,
    color_scale: float = 0.0,
) -> void:
    if bounds.width < 2.0 or bounds.height < 2.0:
        return
    let width = int<-bounds.width
    draw_grid(palette, bounds)

    let available = samples.len()
    var window = columns
    if limit > 0:
        window = limit
    var count = available
    if count > ptr_uint<-window:
        count = ptr_uint<-window
    let first = available - count
    if count == 0 or maximum <= 0.0:
        return

    ## Scale samples across the full graph width.  A 60-sample window fills a
    ## 930 px card after 60 s instead of occupying only 60 px.
    var step = 1.0
    if limit > 0:
        step = bounds.width / window
    let start_x = bounds.x + bounds.width - step * count

    ## Fill under the line at pixel resolution.  Interpolating between samples
    ## avoids the vertical banding of one flat rectangle per sample.
    var pixel_x = start_x
    while pixel_x < bounds.x + bounds.width:
        var t = (pixel_x - start_x) / step
        if t < 0.0:
            t = 0.0
        var i = int<-t
        if i < 0:
            i = 0
        if i >= int<-count:
            i = int<-count - 1
        let fraction = t - i
        let v0 = samples.at(first + ptr_uint<-i)
        var v1 = v0
        if i + 1 < int<-count:
            v1 = samples.at(first + ptr_uint<-(i + 1))
        let value = v0 + (v1 - v0) * fraction
        var ratio = value / maximum
        if ratio < 0.0:
            ratio = 0.0
        if ratio > 1.0:
            ratio = 1.0
        var color_ratio = ratio
        if color_scale > 0.0:
            color_ratio = value / color_scale
            if color_ratio < 0.0:
                color_ratio = 0.0
            if color_ratio > 1.0:
                color_ratio = 1.0
        let top = bounds.y + bounds.height - bounds.height * ratio
        let color = theme.mix(low, high, color_ratio)
        rl.draw_rectangle_rec(
            layout.rect(pixel_x, top, 1.0, bounds.y + bounds.height - top),
            theme.dimmed(color, 210),
        )
        pixel_x += 1.0

    ## A 1.5 px leading line makes the newest sample readable at a glance.
    var line_color = high
    if color_scale > 0.0:
        line_color = theme.heat(palette, samples.last())
    var previous = rl.Vector2(x = bounds.x, y = bounds.y + bounds.height)
    var has_previous = false
    var column: int = 0
    while column < int<-count:
        let index = first + ptr_uint<-column
        let value = samples.at(index)
        var ratio = value / maximum
        if ratio < 0.0:
            ratio = 0.0
        if ratio > 1.0:
            ratio = 1.0
        let point = rl.Vector2(
            x = start_x + step * (column + 0.5),
            y = bounds.y + bounds.height - bounds.height * ratio,
        )
        if has_previous:
            rl.draw_line_ex(previous, point, 1.5, line_color)
        previous = point
        has_previous = true
        column += 1

    ## Bottom baseline.
    rl.draw_line_ex(
        rl.Vector2(x = bounds.x, y = bounds.y + bounds.height),
        rl.Vector2(x = bounds.x + width, y = bounds.y + bounds.height),
        1.0,
        palette.border,
    )


function draw_grid(palette: theme.Theme, bounds: rl.Rectangle) -> void:
    var step: int = 1
    while step < 4:
        let y = bounds.y + bounds.height * step / 4.0
        rl.draw_line_ex(
            rl.Vector2(x = bounds.x, y = y),
            rl.Vector2(x = bounds.x + bounds.width, y = y),
            1.0,
            theme.dimmed(palette.border, 90),
        )
        step += 1


## A compact sparkline that fills the given box, no axes or baseline.
public function sparkline(
    bounds: rl.Rectangle,
    samples: ref[hist.History],
    maximum: float,
    color: rl.Color,
) -> void:
    let width = int<-bounds.width
    let available = samples.len()
    if width <= 1 or available < 2 or maximum <= 0.0:
        return
    var count = available
    if count > ptr_uint<-width:
        count = ptr_uint<-width
    let start_column = width - int<-count
    var previous = rl.Vector2(x = bounds.x, y = bounds.y + bounds.height)
    var has_previous = false
    var column: int = 0
    while column < int<-count:
        let value = samples.at(available - count + ptr_uint<-column)
        var ratio = value / maximum
        if ratio > 1.0:
            ratio = 1.0
        if ratio < 0.0:
            ratio = 0.0
        let point = rl.Vector2(
            x = bounds.x + start_column + column,
            y = bounds.y + bounds.height - bounds.height * ratio,
        )
        if has_previous:
            rl.draw_line_ex(previous, point, 1.0, color)
        previous = point
        has_previous = true
        column += 1


## A pill with a colored dot and one line of text.
public function pill(
    palette: theme.Theme,
    x: float,
    y: float,
    width: float,
    dot: rl.Color,
    label: str,
    value: str,
) -> void:
    let bounds = layout.rect(x, y, width, 24.0)
    rl.draw_rectangle_rounded(bounds, 0.5, 8, palette.panel_alt)
    rl.draw_rectangle_rounded_lines_ex(bounds, 0.5, 8, 1.0, palette.border)
    rl.draw_circle_v(rl.Vector2(x = x + 11.0, y = y + 12.0), 3.0, dot)
    font.draw(font.TextSize.xs, label, x + 20.0, y + 5.0, palette.muted)
    let label_width = font.measure(font.TextSize.xs, label)
    text_right(
        font.TextSize.xs,
        value,
        x + width - 8.0,
        y + 5.0,
        width - 30.0 - label_width,
        palette.text,
    )


public function keycap(palette: theme.Theme, x: float, y: float, label: str) -> float:
    let width = font.measure(font.TextSize.xs, label) + 10.0
    let bounds = layout.rect(x, y, width, 18.0)
    rl.draw_rectangle_rounded(bounds, 0.35, 6, palette.panel_alt)
    rl.draw_rectangle_rounded_lines_ex(bounds, 0.35, 6, 1.0, palette.border_bright)
    font.draw(font.TextSize.xs, label, x + 5.0, y + 2.0, palette.text)
    return width + 4.0

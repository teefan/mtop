## Responsive card layout.  All rectangles are integer pixels.

import std.raylib as rl

public struct Layout:
    width: int
    height: int
    compact: bool
    header: rl.Rectangle
    footer: rl.Rectangle
    cpu: rl.Rectangle
    memory: rl.Rectangle
    network: rl.Rectangle
    disks: rl.Rectangle
    processes: rl.Rectangle
    inspector_width: float

public function compute(width: int, height: int) -> Layout:
    let margin: float = 16.0
    let gap: float = 12.0
    let header_h: float = 62.0
    let footer_h: float = 30.0
    let content_top = header_h + gap
    let content_bottom = float<-height - footer_h - gap
    let content_height = content_bottom - content_top
    let content_width = float<-width - margin * 2.0
    let compact = width < 1280 or height < 780

    if compact:
        ## CPU on top, memory below it, then net/disk, then processes.  The
        ## process table gets the largest share because it is the interactive
        ## surface.
        let cpu_h = content_height * 0.26
        let mem_h = content_height * 0.20
        let net_h = content_height * 0.17
        let proc_h = content_height - cpu_h - mem_h - net_h - gap * 3.0
        let half = (content_width - gap) / 2.0
        return Layout(
            width = width,
            height = height,
            compact = true,
            header = rect(margin, margin, content_width, header_h - margin),
            footer = rect(margin, float<-height - footer_h, content_width, footer_h - 4.0),
            cpu = rect(margin, content_top, content_width, cpu_h),
            memory = rect(margin, content_top + cpu_h + gap, content_width, mem_h),
            network = rect(
                margin,
                content_top + cpu_h + mem_h + gap * 2.0,
                half,
                net_h,
            ),
            disks = rect(
                margin + half + gap,
                content_top + cpu_h + mem_h + gap * 2.0,
                half,
                net_h,
            ),
            processes = rect(
                margin,
                content_top + cpu_h + mem_h + net_h + gap * 3.0,
                content_width,
                proc_h,
            ),
            inspector_width = if content_width > 900.0: 330.0 else: 280.0,
        )

    let top_h = content_height * 0.34
    let mid_h = content_height * 0.22
    let proc_h = content_height - top_h - mid_h - gap * 2.0
    let cpu_w = content_width * 0.62
    let mem_w = content_width - cpu_w - gap
    return Layout(
        width = width,
        height = height,
        compact = false,
        header = rect(margin, margin, content_width, header_h - margin),
        footer = rect(margin, float<-height - footer_h, content_width, footer_h - 4.0),
        cpu = rect(margin, content_top, cpu_w, top_h),
        memory = rect(margin + cpu_w + gap, content_top, mem_w, top_h),
        network = rect(
            margin,
            content_top + top_h + gap,
            (content_width - gap) / 2.0,
            mid_h,
        ),
        disks = rect(
            margin + (content_width - gap) / 2.0 + gap,
            content_top + top_h + gap,
            (content_width - gap) / 2.0,
            mid_h,
        ),
        processes = rect(
            margin,
            content_top + top_h + mid_h + gap * 2.0,
            content_width,
            proc_h,
        ),
        inspector_width = 360.0,
    )

public function rect(x: float, y: float, width: float, height: float) -> rl.Rectangle:
    return rl.Rectangle(x = x, y = y, width = width, height = height)

public function right(value: rl.Rectangle) -> float:
    return value.x + value.width

public function bottom(value: rl.Rectangle) -> float:
    return value.y + value.height

public function inset(value: rl.Rectangle, amount: float) -> rl.Rectangle:
    return rect(
        value.x + amount,
        value.y + amount,
        value.width - amount * 2.0,
        value.height - amount * 2.0,
    )

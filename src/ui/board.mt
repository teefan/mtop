## A virtual 3D mainboard made from Raylib primitives.
##
## The board is a stylized X-ray of the machine: a wireframe CPU package with
## one hot die per core, DIMM bars that fill with memory, a PCIe card with
## spinning fans, M.2 sticks, and electric pulses running along the network and
## storage traces.  It reads the same immutable Snapshot as the 2D cards; no
## `/proc` access lives here.

import data.sample as sample
import format
import std.math as math
import std.raylib as rl
import std.rlgl as rlgl
import ui.draw as draw
import ui.font as font
import ui.layout as layout
import ui.theme as theme

const BOARD_W: float = 22.0
const BOARD_D: float = 16.0
const BOARD_TOP: float = 0.46
const PULSE_CAPACITY: int = 24
const BOARD_Y: float = 0.035

const CPU_X: float = -4.2
const CPU_Z: float = -0.5
const RAM_Z: float = -0.5
const GPU_Z: float = 5.0
const PCH_X: float = 8.0
const PCH_Z: float = 3.0
const M2_Z: float = -6.2

public enum PulseKind: int
    net_down = 0
    net_up = 1
    disk_read = 2
    disk_write = 3


struct Pulse:
    active: bool
    kind: PulseKind
    t: float
    speed: float


struct Hover:
    index: int
    box: rl.BoundingBox

public struct State:
    yaw: float
    pitch: float
    distance: float
    auto_orbit: bool
    idle: float
    net_down_accum: float
    net_up_accum: float
    disk_read_accum: float
    disk_write_accum: float
    pulses: array[Pulse, PULSE_CAPACITY]


extending State:
    public static function create() -> State:
        return State(
            yaw = 0.42,
            pitch = 0.50,
            distance = 28.0,
            auto_orbit = false,
            idle = 0.0,
            net_down_accum = 0.0,
            net_up_accum = 0.0,
            disk_read_accum = 0.0,
            disk_write_accum = 0.0,
            pulses = zero[array[Pulse, PULSE_CAPACITY]],
        )

    public editable function reset_view() -> void:
        this.yaw = 0.42
        this.pitch = 0.50
        this.distance = 28.0
        this.idle = 0.0

    public editable function update(dt: float, snapshot: ref[sample.Snapshot]) -> void:
        var step = dt
        if step < 0.0:
            step = 0.0
        if step > 0.1:
            step = 0.1
        this.idle += step
        if this.auto_orbit and this.idle > 1.8:
            this.yaw += step * 0.10

        var down: double = 0.0
        var up: double = 0.0
        match snapshot.network.selected_interface():
            Option.some as payload:
                down = payload.value.rx_rate
                up = payload.value.tx_rate
            Option.none:
                pass
        let down_level = rate_level(down)
        let up_level = rate_level(up)
        this.net_down_accum = accumulate_pulses(
            ref_of(this),
            this.net_down_accum,
            down_level,
            PulseKind.net_down,
            step,
        )
        this.net_up_accum = accumulate_pulses(
            ref_of(this),
            this.net_up_accum,
            up_level,
            PulseKind.net_up,
            step,
        )

        let read_level = rate_level(snapshot.disks.read_rate)
        let write_level = rate_level(snapshot.disks.write_rate)
        this.disk_read_accum = accumulate_pulses(
            ref_of(this),
            this.disk_read_accum,
            read_level,
            PulseKind.disk_read,
            step,
        )
        this.disk_write_accum = accumulate_pulses(
            ref_of(this),
            this.disk_write_accum,
            write_level,
            PulseKind.disk_write,
            step,
        )

        var index: ptr_uint = 0
        while index < PULSE_CAPACITY:
            var pulse = this.pulses[index]
            if pulse.active:
                pulse.t += step * pulse.speed
                if pulse.t >= 1.0:
                    pulse.active = false
                this.pulses[index] = pulse
            index += 1


## 0..1 visibility for a byte rate.  A quiet link still shows an occasional
## pulse; a saturated one keeps the trace busy.
public function rate_level(rate: double) -> float:
    if rate <= 0.0:
        return 0.0
    let level = math.log10(1.0 + rate) / 8.0
    if level <= 0.0:
        return 0.0
    if level >= 1.0:
        return 1.0
    return float<-level


function accumulate_pulses(
    state: ref[State],
    accumulator: float,
    level: float,
    kind: PulseKind,
    step: float,
) -> float:
    var next = accumulator
    if level <= 0.0:
        return 0.0
    next += step * (0.7 + level * 8.0)
    var spawned: int = 0
    while next >= 1.0 and spawned < 3:
        spawn_pulse(state, kind, 1.0 + level * 0.8)
        next -= 1.0
        spawned += 1
    if next > 3.0:
        next = 3.0
    return next


function spawn_pulse(state: ref[State], kind: PulseKind, speed: float) -> void:
    var index: ptr_uint = 0
    while index < PULSE_CAPACITY:
        if not state.pulses[index].active:
            state.pulses[index] = Pulse(
                active = true,
                kind = kind,
                t = 0.0,
                speed = speed,
            )
            return
        index += 1


public function point_on_path(points: span[rl.Vector3], t: float) -> rl.Vector3:
    if points.len == 0:
        return rl.Vector3(x = 0.0, y = 0.0, z = 0.0)
    if points.len == 1:
        return unsafe: read(points.data)
    var total: double = 0.0
    var index: ptr_uint = 0
    while index + 1 < points.len:
        total += segment_length(
            unsafe: read(points.data + index),
            unsafe: read(points.data + index + 1),
        )
        index += 1
    if total <= 0.0001:
        return unsafe: read(points.data)
    let clamped = clamp_float(t, 0.0, 1.0)
    var target = double<-clamped * total
    var walked: double = 0.0
    index = 0
    while index + 1 < points.len:
        let start = unsafe: read(points.data + index)
        let stop = unsafe: read(points.data + index + 1)
        let length = segment_length(start, stop)
        if target <= walked + length:
            var fraction = 0.0
            if length > 0.0001:
                fraction = float<-((target - walked) / length)
            return lerp3(start, stop, clamp_float(fraction, 0.0, 1.0))
        walked += length
        index += 1
    return unsafe: read(points.data + points.len - 1)


## Draw the scene.  The 3D part fills the whole window; the HUD and labels are
## 2D overlays so the header and footer stay crisp on top.
public function draw(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    screen_width: int,
    screen_height: int,
    snapshot: ref[sample.Snapshot],
    state: ref[State],
    clock: double,
    dt: float,
) -> void:
    state.update(dt, snapshot)
    let camera = make_camera(state, screen_height)
    let hover = hover_at(camera, bounds)

    rl.draw_rectangle(
        0, 0, screen_width, screen_height, theme.color(4, 8, 6, 214)
    )
    rl.begin_mode_3d(camera)
    draw_floor(palette)
    draw_board(palette)
    draw_traces(palette)
    draw_cpu(palette, snapshot, clock)
    draw_memory(palette, snapshot, clock)
    draw_gpu(palette, snapshot, clock)
    draw_storage(palette, snapshot, clock)
    draw_chipset(palette, snapshot, clock)
    draw_network(palette, snapshot, clock)
    draw_power(palette)
    draw_fans(palette, snapshot, clock)
    draw_pulses(palette, state)
    if hover.index >= 0:
        rl.draw_bounding_box(hover.box, theme.dimmed(palette.accent, 210))
    rl.end_mode_3d()

    draw_bands(screen_width, screen_height)
    draw_labels(palette, camera, bounds, snapshot)
    draw_hud(palette, bounds, snapshot, state, clock)
    if hover.index >= 0:
        draw_tooltip(palette, bounds, hover.index, snapshot)


function make_camera(state: ref[State], screen_height: int) -> rl.Camera3D:
    let target = rl.Vector3(x = 0.0, y = 0.55, z = -0.2)
    let yaw = double<-state.yaw
    let pitch = double<-state.pitch
    var fit = 1.0
    if screen_height < 980:
        fit = 900.0 / float<-screen_height
        if fit < 1.0:
            fit = 1.0
    if pitch > 0.78:
        fit *= 1.0 + float<-(pitch - 0.78) * 0.45
    let distance = double<-state.distance * fit
    let position = rl.Vector3(
        x = float<-(double<-target.x + distance * math.cos(pitch) * math.sin(yaw)),
        y = float<-(double<-target.y + distance * math.sin(pitch)),
        z = float<-(double<-target.z + distance * math.cos(pitch) * math.cos(yaw)),
    )
    return rl.Camera3D(
        position = position,
        target = target,
        up = rl.Vector3(x = 0.0, y = 1.0, z = 0.0),
        fovy = 45.0,
        projection = int<-rl.CameraProjection.CAMERA_PERSPECTIVE,
    )


function draw_floor(palette: theme.Theme) -> void:
    let grid = theme.dimmed(palette.border, 42)
    var index: int = -20
    while index <= 20:
        let value = float<-index
        rl.draw_line_3d(
            rl.Vector3(x = -20.0, y = -0.7, z = value),
            rl.Vector3(x = 20.0, y = -0.7, z = value),
            grid,
        )
        rl.draw_line_3d(
            rl.Vector3(x = value, y = -0.7, z = -20.0),
            rl.Vector3(x = value, y = -0.7, z = 20.0),
            grid,
        )
        index += 2
    rl.draw_plane(
        rl.Vector3(x = 0.0, y = -0.68, z = 0.0),
        rl.Vector2(x = 27.0, y = 21.0),
        theme.color(0, 0, 0, 105),
    )
    rl.draw_plane(
        rl.Vector3(x = 0.0, y = -0.66, z = 0.0),
        rl.Vector2(x = 17.0, y = 12.0),
        theme.color(20, 44, 31, 36),
    )


function draw_board(palette: theme.Theme) -> void:
    rl.draw_cube(
        rl.Vector3(x = 0.0, y = 0.20, z = 0.0),
        BOARD_W,
        0.40,
        BOARD_D,
        palette.panel,
    )
    rl.draw_cube(
        rl.Vector3(x = 0.0, y = 0.43, z = 0.0),
        BOARD_W - 0.5,
        0.06,
        BOARD_D - 0.5,
        theme.mix(palette.panel_alt, palette.cpu_accent, 0.12),
    )
    rl.draw_cube_wires(
        rl.Vector3(x = 0.0, y = 0.20, z = 0.0),
        BOARD_W,
        0.40,
        BOARD_D,
        palette.border_bright,
    )
    let edge = theme.dimmed(palette.disk_accent, 135)
    rl.draw_cube(
        rl.Vector3(x = 0.0, y = BOARD_TOP + 0.01, z = -BOARD_D / 2.0 + 0.06),
        BOARD_W - 0.2,
        0.02,
        0.08,
        edge,
    )
    rl.draw_cube(
        rl.Vector3(x = 0.0, y = BOARD_TOP + 0.01, z = BOARD_D / 2.0 - 0.06),
        BOARD_W - 0.2,
        0.02,
        0.08,
        edge,
    )
    rl.draw_cube(
        rl.Vector3(x = -BOARD_W / 2.0 + 0.06, y = BOARD_TOP + 0.01, z = 0.0),
        0.08,
        0.02,
        BOARD_D - 0.2,
        edge,
    )
    rl.draw_cube(
        rl.Vector3(x = BOARD_W / 2.0 - 0.06, y = BOARD_TOP + 0.01, z = 0.0),
        0.08,
        0.02,
        BOARD_D - 0.2,
        edge,
    )

    let holes: array[rl.Vector3, 4] = (
        rl.Vector3(x = -10.2, y = BOARD_TOP + 0.02, z = -7.2),
        rl.Vector3(x = 10.2, y = BOARD_TOP + 0.02, z = -7.2),
        rl.Vector3(x = -10.2, y = BOARD_TOP + 0.02, z = 7.2),
        rl.Vector3(x = 10.2, y = BOARD_TOP + 0.02, z = 7.2),
    )
    var index: ptr_uint = 0
    while index < holes.as_span().len:
        let hole = holes[index]
        rl.draw_cylinder(hole, 0.42, 0.42, 0.035, 12, edge)
        rl.draw_cylinder(
            rl.Vector3(x = hole.x, y = hole.y + 0.03, z = hole.z),
            0.28,
            0.28,
            0.02,
            12,
            palette.bg,
        )
        index += 1

    ## A few cosmetic capacitors and solder pads around the VRM and audio.
    let caps: array[rl.Vector3, 8] = (
        rl.Vector3(x = -9.7, y = BOARD_TOP, z = -4.0),
        rl.Vector3(x = -9.7, y = BOARD_TOP, z = -2.8),
        rl.Vector3(x = -9.7, y = BOARD_TOP, z = 1.0),
        rl.Vector3(x = -9.7, y = BOARD_TOP, z = 2.2),
        rl.Vector3(x = -7.0, y = BOARD_TOP, z = 6.9),
        rl.Vector3(x = -5.8, y = BOARD_TOP, z = 6.9),
        rl.Vector3(x = 9.7, y = BOARD_TOP, z = 7.0),
        rl.Vector3(x = 8.6, y = BOARD_TOP, z = 7.0),
    )
    index = 0
    while index < caps.as_span().len:
        let cap = caps[index]
        rl.draw_cylinder(cap, 0.13, 0.13, 0.32, 10, palette.muted)
        rl.draw_cylinder(
            rl.Vector3(x = cap.x, y = cap.y + 0.31, z = cap.z),
            0.10,
            0.10,
            0.04,
            10,
            palette.disk_accent,
        )
        index += 1


function draw_traces(palette: theme.Theme) -> void:
    let brass = theme.dimmed(palette.disk_accent, 118)
    let cpu_bus = theme.dimmed(palette.cpu_accent, 94)
    let power = theme.dimmed(palette.warn, 100)
    let memory_bus: array[rl.Vector3, 4] = (
        rl.Vector3(x = -1.6, y = BOARD_TOP + BOARD_Y, z = -0.5),
        rl.Vector3(x = 0.8, y = BOARD_TOP + BOARD_Y, z = -0.5),
        rl.Vector3(x = 0.8, y = BOARD_TOP + BOARD_Y, z = -3.8),
        rl.Vector3(x = 7.2, y = BOARD_TOP + BOARD_Y, z = -3.8),
    )
    trace(memory_bus.as_span(), cpu_bus)
    var slot: int = 0
    while slot < 4:
        let x = 2.4 + float<-slot * 1.45
        let branch: array[rl.Vector3, 2] = (
            rl.Vector3(x = x, y = BOARD_TOP + BOARD_Y, z = -3.8),
            rl.Vector3(x = x, y = BOARD_TOP + BOARD_Y, z = -3.25),
        )
        trace(branch.as_span(), brass)
        slot += 1

    let pch_bus: array[rl.Vector3, 3] = (
        rl.Vector3(x = -1.4, y = BOARD_TOP + BOARD_Y, z = 0.9),
        rl.Vector3(x = 4.0, y = BOARD_TOP + BOARD_Y, z = 1.8),
        rl.Vector3(x = 6.8, y = BOARD_TOP + BOARD_Y, z = 2.8),
    )
    trace(pch_bus.as_span(), brass)

    let gpu_bus: array[rl.Vector3, 2] = (
        rl.Vector3(x = CPU_X, y = BOARD_TOP + BOARD_Y, z = 2.0),
        rl.Vector3(x = CPU_X, y = BOARD_TOP + BOARD_Y, z = 3.8),
    )
    trace(gpu_bus.as_span(), cpu_bus)

    let m2_bus: array[rl.Vector3, 3] = (
        rl.Vector3(x = 7.1, y = BOARD_TOP + BOARD_Y, z = 2.8),
        rl.Vector3(x = 4.2, y = BOARD_TOP + BOARD_Y, z = -5.4),
        rl.Vector3(x = 0.0, y = BOARD_TOP + BOARD_Y, z = -6.2),
    )
    trace(m2_bus.as_span(), brass)

    let atx_bus: array[rl.Vector3, 5] = (
        rl.Vector3(x = 10.3, y = BOARD_TOP + BOARD_Y, z = -2.0),
        rl.Vector3(x = 9.2, y = BOARD_TOP + BOARD_Y, z = -2.0),
        rl.Vector3(x = 8.2, y = BOARD_TOP + BOARD_Y, z = -1.2),
        rl.Vector3(x = 0.0, y = BOARD_TOP + BOARD_Y, z = -1.2),
        rl.Vector3(x = -1.8, y = BOARD_TOP + BOARD_Y, z = -0.8),
    )
    trace(atx_bus.as_span(), power)
    let eps_bus: array[rl.Vector3, 4] = (
        rl.Vector3(x = -9.4, y = BOARD_TOP + BOARD_Y, z = -6.8),
        rl.Vector3(x = -9.0, y = BOARD_TOP + BOARD_Y, z = -4.8),
        rl.Vector3(x = -9.0, y = BOARD_TOP + BOARD_Y, z = -2.0),
        rl.Vector3(x = -6.8, y = BOARD_TOP + BOARD_Y, z = -1.2),
    )
    trace(eps_bus.as_span(), power)

    ## A sparse decorative grid of vias keeps the empty PCB alive.
    var x_index: int = 0
    while x_index < 9:
        var z_index: int = 0
        while z_index < 7:
            let x = -10.0 + float<-x_index * 2.4
            let z = -7.0 + float<-z_index * 2.2
            let pad_color = theme.dimmed(palette.disk_accent, 34)
            rl.draw_cylinder(
                rl.Vector3(x = x, y = BOARD_TOP + 0.01, z = z),
                0.035,
                0.035,
                0.01,
                6,
                pad_color,
            )
            z_index += 1
        x_index += 1


function draw_cpu(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    let socket = rl.Vector3(x = CPU_X, y = BOARD_TOP + 0.06, z = CPU_Z)
    box(socket, 4.8, 0.12, 4.8, palette.panel_alt, palette.border_bright)
    box(
        rl.Vector3(x = CPU_X, y = BOARD_TOP + 0.13, z = CPU_Z),
        4.1,
        0.08,
        4.1,
        theme.mix(palette.panel, palette.cpu_accent, 0.16),
        palette.cpu_accent,
    )

    var count = snapshot.cpu.core_count
    if count < 1:
        count = 1
    var columns: int = 4
    if count > 16:
        columns = 6
    if count > 36:
        columns = 8
    var shown = count
    if shown > 64:
        shown = 64
    let area: float = 3.35
    let cell = area / float<-columns
    let core_size = cell * 0.70

    var index: int = 0
    while index < shown:
        let column = index % columns
        let row = index / columns
        let x = CPU_X - area / 2.0 + cell * (float<-column + 0.5)
        let z = CPU_Z - area / 2.0 + cell * (float<-row + 0.5)
        let percent = snapshot.cpu.cores[index]
        let heat = theme.heat(palette, percent)
        let body = theme.mix(palette.panel_alt, heat, 0.35)
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.24, z = z),
            core_size,
            0.14,
            core_size,
            body,
        )
        rl.draw_cube_wires(
            rl.Vector3(x = x, y = BOARD_TOP + 0.24, z = z),
            core_size,
            0.14,
            core_size,
            theme.dimmed(heat, 160),
        )
        let pulse = float<-(0.85 + 0.15 * math.sin(clock * 1.8 + double<-index * 0.7))
        let die = theme.mix(heat, palette.text, 0.05 + 0.06 * pulse)
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.325, z = z),
            core_size * 0.82,
            0.05,
            core_size * 0.82,
            die,
        )
        if percent > 0.5:
            let alpha = int<-clamp_float(32.0 + percent * 0.8, 32.0, 115.0)
            rl.draw_cube(
                rl.Vector3(x = x, y = BOARD_TOP + 0.36, z = z),
                core_size * 1.18,
                0.018,
                core_size * 1.18,
                theme.dimmed(heat, ubyte<-alpha),
            )
        index += 1

    ## The package lid is wireframe plus a thin glass plate: the heat map stays
    ## readable from every camera angle.
    let lid_y = BOARD_TOP + 0.56
    rl.draw_cube_wires(
        rl.Vector3(x = CPU_X, y = lid_y, z = CPU_Z),
        4.0,
        0.38,
        4.0,
        theme.dimmed(palette.cpu_accent, 140),
    )
    rl.draw_cube_wires(
        rl.Vector3(x = CPU_X, y = lid_y, z = CPU_Z),
        3.62,
        0.30,
        3.62,
        theme.dimmed(palette.cpu_accent, 75),
    )
    let posts: array[rl.Vector3, 4] = (
        rl.Vector3(x = CPU_X - 1.9, y = BOARD_TOP + 0.37, z = CPU_Z - 1.9),
        rl.Vector3(x = CPU_X + 1.9, y = BOARD_TOP + 0.37, z = CPU_Z - 1.9),
        rl.Vector3(x = CPU_X - 1.9, y = BOARD_TOP + 0.37, z = CPU_Z + 1.9),
        rl.Vector3(x = CPU_X + 1.9, y = BOARD_TOP + 0.37, z = CPU_Z + 1.9),
    )
    index = 0
    while index < posts.as_span().len:
        let post = posts[index]
        rl.draw_cylinder(post, 0.045, 0.045, 0.38, 6, palette.cpu_accent)
        index += 1


function draw_memory(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    let used = clamp_float(snapshot.memory.used_percent / 100.0, 0.0, 1.0)
    var slot: int = 0
    while slot < 4:
        let x = 2.4 + float<-slot * 1.45
        box(
            rl.Vector3(x = x, y = BOARD_TOP + 0.09, z = RAM_Z),
            0.62,
            0.18,
            5.8,
            palette.panel_alt,
            palette.border,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.20, z = RAM_Z - 2.9),
            0.72,
            0.18,
            0.24,
            palette.muted,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.20, z = RAM_Z + 2.9),
            0.72,
            0.18,
            0.24,
            palette.muted,
        )

        let body_height: float = 1.34
        let body_bottom = BOARD_TOP + 0.14
        let body_y = body_bottom + body_height / 2.0
        let body_top = body_bottom + body_height
        let body_color = theme.mix(palette.panel_alt, palette.border_bright, 0.35)
        ## A dark stick body with a bright fill band wrapped around the bottom:
        ## the level reads from any camera angle instead of hiding inside a box.
        rl.draw_cube(
            rl.Vector3(x = x, y = body_y, z = RAM_Z),
            0.40,
            body_height,
            5.36,
            body_color,
        )
        let fill_height = (body_height - 0.10) * used
        if fill_height > 0.01:
            let fill = theme.mix(palette.mem_cached, palette.mem_used, 0.85)
            let base_y = body_bottom + 0.05
            let center_y = base_y + fill_height / 2.0
            let top_y = base_y + fill_height
            ## Thin gauge panels on all four faces: the fill reads as a level,
            ## never as a full-height block when the camera looks down.
            rl.draw_cube(
                rl.Vector3(x = x + 0.205, y = center_y, z = RAM_Z),
                0.02,
                fill_height,
                5.30,
                fill,
            )
            rl.draw_cube(
                rl.Vector3(x = x - 0.205, y = center_y, z = RAM_Z),
                0.02,
                fill_height,
                5.30,
                fill,
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = center_y, z = RAM_Z + 2.69),
                0.36,
                fill_height,
                0.02,
                fill,
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = center_y, z = RAM_Z - 2.69),
                0.36,
                fill_height,
                0.02,
                fill,
            )
            let pulse = float<-(0.8 + 0.2 * math.sin(clock * 2.0 + double<-slot))
            let top_color = theme.mix(fill, palette.text, 0.32 + 0.18 * pulse)
            rl.draw_cube(
                rl.Vector3(x = x + 0.205, y = top_y, z = RAM_Z),
                0.03,
                0.025,
                5.36,
                top_color,
            )
            rl.draw_cube(
                rl.Vector3(x = x - 0.205, y = top_y, z = RAM_Z),
                0.03,
                0.025,
                5.36,
                top_color,
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = top_y, z = RAM_Z + 2.69),
                0.39,
                0.025,
                0.03,
                top_color,
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = top_y, z = RAM_Z - 2.69),
                0.39,
                0.025,
                0.03,
                top_color,
            )
        rl.draw_cube(
            rl.Vector3(x = x, y = body_top + 0.02, z = RAM_Z),
            0.46,
            0.06,
            5.42,
            theme.mix(palette.panel_alt, palette.muted, 0.62),
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = body_top + 0.06, z = RAM_Z + 2.62),
            0.44,
            0.02,
            0.10,
            theme.dimmed(palette.mem_accent, 220),
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.105, z = RAM_Z),
            0.46,
            0.045,
            5.5,
            theme.dimmed(palette.disk_accent, 205),
        )
        ## The keying notch in the contact edge.
        rl.draw_cube(
            rl.Vector3(x = x, y = body_bottom + 0.08, z = RAM_Z),
            0.56,
            0.12,
            0.22,
            palette.bg,
        )
        slot += 1


function draw_gpu(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    box(
        rl.Vector3(x = -3.5, y = BOARD_TOP + 0.08, z = GPU_Z),
        10.8,
        0.16,
        0.55,
        palette.panel_alt,
        palette.border,
    )
    rl.draw_cube(
        rl.Vector3(x = -3.5, y = BOARD_TOP + 0.18, z = GPU_Z),
        10.2,
        0.03,
        0.34,
        theme.dimmed(palette.disk_accent, 210),
    )
    if not snapshot.gpu.valid:
        return

    let card_x = -3.5
    box(
        rl.Vector3(x = card_x, y = BOARD_TOP + 0.40, z = GPU_Z),
        10.6,
        0.36,
        2.25,
        theme.mix(palette.panel, palette.proc_accent, 0.20),
        palette.proc_accent,
    )
    rl.draw_cube(
        rl.Vector3(x = card_x, y = BOARD_TOP + 0.61, z = GPU_Z),
        10.2,
        0.05,
        1.95,
        theme.mix(palette.panel_alt, palette.proc_accent, 0.16),
    )
    let utilization = snapshot.gpu.utilization
    let glow = theme.heat(palette, utilization)
    let edge_glow = theme.mix(glow, palette.text, 0.22)
    rl.draw_cube(
        rl.Vector3(x = card_x, y = BOARD_TOP + 0.645, z = GPU_Z - 0.98),
        9.8,
        0.02,
        0.12,
        edge_glow,
    )
    rl.draw_cube(
        rl.Vector3(x = card_x, y = BOARD_TOP + 0.645, z = GPU_Z + 0.98),
        9.8,
        0.02,
        0.12,
        theme.dimmed(glow, 160),
    )

    var fan: int = 0
    let speed = 2.2 + double<-utilization * 0.13
    let blade_color = theme.mix(glow, palette.text, 0.42)
    while fan < 2:
        let fan_x = card_x - 2.2 + float<-fan * 4.4
        draw_fan(
            palette,
            rl.Vector3(x = fan_x, y = BOARD_TOP + 0.67, z = GPU_Z),
            0.92,
            clock * speed + double<-fan * 1.4,
            blade_color,
        )
        fan += 1

    var memory_chip: int = 0
    while memory_chip < 4:
        let x = card_x - 4.2 + float<-memory_chip * 1.0
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.665, z = GPU_Z + 0.62),
            0.55,
            0.04,
            0.28,
            theme.dimmed(palette.mem_cached, 115),
        )
        memory_chip += 1


function draw_storage(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    var slot: int = 0
    while slot < 2:
        let z = M2_Z + float<-slot * 1.25
        box(
            rl.Vector3(x = 0.0, y = BOARD_TOP + 0.07, z = z),
            4.9,
            0.14,
            0.48,
            palette.panel_alt,
            palette.border,
        )
        box(
            rl.Vector3(x = 0.0, y = BOARD_TOP + 0.21, z = z),
            4.4,
            0.12,
            0.38,
            theme.mix(palette.panel, palette.disk_accent, 0.14),
            palette.disk_accent,
        )
        let activity = theme.heat(palette, float<-clamp_float(
            float<-(snapshot.disks.read_rate + snapshot.disks.write_rate) / 65536.0,
            0.0,
            100.0,
        ))
        let blink = 0.55 + 0.45 * math.sin(clock * 7.0 + double<-slot * 2.0)
        rl.draw_sphere(
            rl.Vector3(x = 2.25, y = BOARD_TOP + 0.25, z = z),
            0.06,
            theme.dimmed(activity, ubyte<-int<-(75.0 + 180.0 * blink)),
        )
        slot += 1
    ## SATA port bank, mostly for the silhouette.
    var port: int = 0
    while port < 4:
        let z = 5.5 + float<-port * 0.42
        box(
            rl.Vector3(x = 9.8, y = BOARD_TOP + 0.12, z = z),
            0.8,
            0.22,
            0.3,
            palette.panel_alt,
            palette.disk_accent,
        )
        port += 1


function draw_chipset(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    box(
        rl.Vector3(x = PCH_X, y = BOARD_TOP + 0.08, z = PCH_Z),
        2.4,
        0.16,
        2.4,
        palette.panel_alt,
        palette.border,
    )
    let activity = theme.mix(
        palette.proc_accent,
        palette.disk_accent,
        rate_level(snapshot.disks.read_rate + snapshot.disks.write_rate),
    )
    var fin: int = 0
    while fin < 5:
        let z = PCH_Z - 0.8 + float<-fin * 0.4
        rl.draw_cube(
            rl.Vector3(x = PCH_X, y = BOARD_TOP + 0.40, z = z),
            2.0,
            0.42,
            0.16,
            theme.mix(palette.panel_alt, activity, 0.18),
        )
        fin += 1
    let blink = 0.55 + 0.45 * math.sin(clock * 4.5)
    rl.draw_sphere(
        rl.Vector3(x = PCH_X - 1.5, y = BOARD_TOP + 0.24, z = PCH_Z + 1.5),
        0.07,
        theme.dimmed(activity, ubyte<-int<-(70.0 + 170.0 * blink)),
    )


function draw_network(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    ## Rear I/O block and the RJ45 cage.
    box(
        rl.Vector3(x = 9.4, y = BOARD_TOP + 0.48, z = -7.55),
        2.0,
        1.0,
        0.42,
        palette.panel_alt,
        palette.border_bright,
    )
    box(
        rl.Vector3(x = 9.4, y = BOARD_TOP + 0.50, z = -7.25),
        1.15,
        0.58,
        0.25,
        theme.color(8, 12, 10, 255),
        palette.net_accent,
    )
    var pin: int = 0
    while pin < 4:
        let x = 9.0 + float<-pin * 0.26
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.30, z = -7.12),
            0.09,
            0.06,
            0.10,
            theme.dimmed(palette.disk_accent, 220),
        )
        pin += 1
    rl.draw_cube(
        rl.Vector3(x = 9.4, y = BOARD_TOP + 0.82, z = -7.55),
        1.8,
        0.08,
        0.30,
        palette.net_accent,
    )
    let net = snapshot.network.selected_interface()
    var connected = false
    match net:
        Option.some as payload:
            connected = payload.value.connected
        Option.none:
            pass
    let blink = 0.45 + 0.55 * math.sin(clock * 8.0)
    rl.draw_sphere(
        rl.Vector3(x = 10.15, y = BOARD_TOP + 0.62, z = -7.10),
        0.065,
        if connected: theme.dimmed(
            palette.net_down, ubyte<-int<-(90.0 + 160.0 * blink)
        ) else: palette.dim,
    )
    rl.draw_sphere(
        rl.Vector3(x = 10.15, y = BOARD_TOP + 0.48, z = -7.10),
        0.055,
        if connected: palette.net_up else: palette.dim,
    )
    ## NIC and the traces are drawn here; the moving pulses are separate.
    box(
        rl.Vector3(x = 8.3, y = BOARD_TOP + 0.10, z = -6.0),
        1.2,
        0.18,
        1.2,
        palette.panel_alt,
        palette.net_accent,
    )
    trace(net_path().as_span(), theme.dimmed(palette.net_accent, 76))


function draw_power(palette: theme.Theme) -> void:
    ## 24-pin ATX, 8-pin EPS, and front-panel headers.
    box(
        rl.Vector3(x = 10.5, y = BOARD_TOP + 0.32, z = -2.0),
        0.8,
        0.62,
        2.0,
        palette.panel_alt,
        palette.disk_accent,
    )
    var pin: int = 0
    while pin < 6:
        let z = -2.8 + float<-pin * 0.32
        rl.draw_cube(
            rl.Vector3(x = 10.5, y = BOARD_TOP + 0.64, z = z),
            0.38,
            0.05,
            0.22,
            palette.muted,
        )
        pin += 1
    box(
        rl.Vector3(x = -9.5, y = BOARD_TOP + 0.28, z = -7.0),
        0.9,
        0.54,
        1.7,
        palette.panel_alt,
        palette.disk_accent,
    )
    var eps: int = 0
    while eps < 4:
        let x = -9.8 + float<-eps * 0.2
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.56, z = -7.0),
            0.10,
            0.04,
            0.9,
            palette.muted,
        )
        eps += 1
    ## Front-panel and USB headers along the front edge.
    box(
        rl.Vector3(x = 4.6, y = BOARD_TOP + 0.10, z = 7.2),
        1.5,
        0.18,
        0.55,
        palette.panel_alt,
        palette.border_bright,
    )
    box(
        rl.Vector3(x = 7.0, y = BOARD_TOP + 0.10, z = 7.2),
        1.0,
        0.18,
        0.55,
        palette.panel_alt,
        palette.border_bright,
    )
    ## CMOS coin cell and audio island on the left-front corner.
    rl.draw_cylinder(
        rl.Vector3(x = -9.6, y = BOARD_TOP + 0.04, z = 5.6),
        0.55,
        0.55,
        0.10,
        20,
        palette.muted,
    )
    rl.draw_cylinder(
        rl.Vector3(x = -9.6, y = BOARD_TOP + 0.14, z = 5.6),
        0.42,
        0.42,
        0.03,
        20,
        palette.disk_accent,
    )
    box(
        rl.Vector3(x = -7.0, y = BOARD_TOP + 0.08, z = 6.5),
        1.6,
        0.14,
        1.2,
        palette.panel_alt,
        palette.border,
    )
    ## VRM heatsinks next to the socket.
    let sink: array[rl.Vector3, 2] = (
        rl.Vector3(x = -9.0, y = BOARD_TOP + 0.24, z = -1.8),
        rl.Vector3(x = -9.0, y = BOARD_TOP + 0.24, z = 1.4),
    )
    var index: ptr_uint = 0
    while index < sink.as_span().len:
        let at = sink[index]
        box(
            at,
            1.2,
            0.40,
            2.0,
            palette.panel_alt,
            palette.border_bright,
        )
        var fin: int = 0
        while fin < 4:
            let z = at.z - 0.7 + float<-fin * 0.46
            rl.draw_cube(
                rl.Vector3(x = at.x, y = at.y + 0.24, z = z),
                0.95,
                0.16,
                0.18,
                theme.mix(palette.panel_alt, palette.warn, 0.16),
            )
            fin += 1
        index += 1


function draw_fans(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    ## The chipset gets a small, slow fan; the GPU fans already spin above.
    var temperature = snapshot.cpu.temp_c
    if temperature < -100.0:
        temperature = snapshot.cpu.total_percent
    let speed = 1.0 + double<-clamp_float(temperature - 30.0, 0.0, 60.0) * 0.06
    draw_fan(
        palette,
        rl.Vector3(x = PCH_X, y = BOARD_TOP + 0.70, z = PCH_Z),
        0.62,
        clock * speed,
        palette.accent2,
    )


function draw_fan(
    palette: theme.Theme,
    center: rl.Vector3,
    radius: float,
    phase: double,
    color: rl.Color,
) -> void:
    rl.draw_cylinder(
        rl.Vector3(x = center.x, y = center.y - 0.02, z = center.z),
        radius,
        radius,
        0.04,
        18,
        theme.dimmed(palette.panel_alt, 220),
    )
    rl.draw_cylinder(
        rl.Vector3(x = center.x, y = center.y + 0.01, z = center.z),
        radius * 0.98,
        radius * 0.98,
        0.012,
        18,
        theme.dimmed(color, 46),
    )
    rl.draw_cylinder_wires(
        rl.Vector3(x = center.x, y = center.y - 0.02, z = center.z),
        radius,
        radius,
        0.06,
        18,
        theme.dimmed(color, 210),
    )
    rl.draw_cylinder(
        rl.Vector3(x = center.x, y = center.y + 0.02, z = center.z),
        0.11,
        0.11,
        0.10,
        10,
        theme.mix(palette.muted, color, 0.35),
    )
    let blade_color = theme.mix(color, palette.text, 0.18)
    rl.draw_sphere(
        rl.Vector3(x = center.x, y = center.y + 0.09, z = center.z),
        0.10,
        blade_color,
    )
    let hub = rl.Vector3(x = center.x, y = center.y + 0.055, z = center.z)
    var blade: int = 0
    while blade < 7:
        let angle = phase + double<-blade * (6.283185307 / 7.0)
        let next = angle + 0.62
        let leading = rl.Vector3(
            x = center.x + float<-(math.cos(angle) * double<-radius * 0.92),
            y = hub.y,
            z = center.z + float<-(math.sin(angle) * double<-radius * 0.92),
        )
        let trailing = rl.Vector3(
            x = center.x + float<-(math.cos(next) * double<-radius * 0.92),
            y = hub.y,
            z = center.z + float<-(math.sin(next) * double<-radius * 0.92),
        )
        rl.draw_triangle_3d(
            hub,
            leading,
            trailing,
            theme.dimmed(blade_color, 155),
        )
        rl.draw_triangle_3d(
            hub,
            trailing,
            leading,
            theme.dimmed(blade_color, 155),
        )
        rl.draw_cylinder_ex(hub, leading, 0.035, 0.015, 4, blade_color)
        blade += 1


function draw_pulses(palette: theme.Theme, state: ref[State]) -> void:
    ## Packets are an X-ray overlay: draw them over the components so a busy
    ## trace never disappears behind a DIMM or the GPU.
    rlgl.disable_depth_test()
    var index: ptr_uint = 0
    while index < PULSE_CAPACITY:
        let pulse = state.pulses[index]
        if pulse.active:
            let base = pulse_color(palette, pulse.kind)
            let color = theme.mix(base, palette.text, 0.55)
            let point = pulse_point(pulse.kind, pulse.t)
            let spark_top = rl.Vector3(
                x = point.x, y = point.y + 0.22, z = point.z
            )
            rl.draw_cylinder_ex(
                point,
                spark_top,
                0.04,
                0.008,
                6,
                theme.dimmed(color, 200),
            )
            if pulse.t > 0.02:
                let tail = pulse_point(pulse.kind, pulse.t - 0.04)
                rl.draw_cylinder_ex(tail, point, 0.045, 0.06, 6, color)
            rl.draw_sphere(point, 0.15, color)
            rl.draw_sphere(point, 0.28, theme.dimmed(base, 55))
            if pulse.t > 0.05:
                let trail = pulse_point(pulse.kind, pulse.t - 0.06)
                rl.draw_sphere(trail, 0.07, theme.dimmed(color, 140))
        index += 1
    rlgl.enable_depth_test()


public function active_pulse_count(state: ref[State]) -> int:
    var count: int = 0
    var index: ptr_uint = 0
    while index < PULSE_CAPACITY:
        if state.pulses[index].active:
            count += 1
        index += 1
    return count


function pulse_color(palette: theme.Theme, kind: PulseKind) -> rl.Color:
    return match kind:
        PulseKind.net_down: palette.net_down
        PulseKind.net_up: palette.net_up
        PulseKind.disk_read: palette.disk_accent
        PulseKind.disk_write: palette.mem_used


function pulse_point(kind: PulseKind, t: float) -> rl.Vector3:
    let path = net_path()
    var amount = t
    if kind == PulseKind.net_up:
        amount = 1.0 - t
    if kind == PulseKind.disk_read or kind == PulseKind.disk_write:
        let disk = disk_path()
        var disk_amount = t
        if kind == PulseKind.disk_write:
            disk_amount = 1.0 - t
        var disk_point = point_on_path(disk.as_span(), disk_amount)
        disk_point.y += 0.22
        return disk_point
    var point = point_on_path(path.as_span(), amount)
    point.y += 0.22
    return point


function net_path() -> array[rl.Vector3, 8]:
    let y = BOARD_TOP + BOARD_Y
    return array[rl.Vector3, 8](
        rl.Vector3(x = 9.2, y = y, z = -7.2),
        rl.Vector3(x = 8.3, y = y, z = -6.0),
        rl.Vector3(x = 8.2, y = y, z = -4.0),
        rl.Vector3(x = 8.2, y = y, z = 2.6),
        rl.Vector3(x = 6.6, y = y, z = 2.9),
        rl.Vector3(x = 5.0, y = y, z = 2.6),
        rl.Vector3(x = 1.0, y = y, z = 1.4),
        rl.Vector3(x = -1.5, y = y, z = -0.2),
    )


function disk_path() -> array[rl.Vector3, 8]:
    let y = BOARD_TOP + BOARD_Y
    return array[rl.Vector3, 8](
        rl.Vector3(x = 0.0, y = y, z = M2_Z),
        rl.Vector3(x = 4.0, y = y, z = -5.8),
        rl.Vector3(x = 6.8, y = y, z = -4.0),
        rl.Vector3(x = 7.6, y = y, z = 2.0),
        rl.Vector3(x = 6.2, y = y, z = 2.8),
        rl.Vector3(x = 4.0, y = y, z = 2.6),
        rl.Vector3(x = 1.0, y = y, z = 1.4),
        rl.Vector3(x = -1.5, y = y, z = -0.2),
    )


function draw_bands(
    screen_width: int,
    screen_height: int,
) -> void:
    let top = theme.color(4, 8, 6, 224)
    let clear = theme.color(4, 8, 6, 0)
    rl.draw_rectangle_gradient_v(0, 0, screen_width, 92, top, clear)
    rl.draw_rectangle_gradient_v(
        0, screen_height - 58, screen_width, 58, clear, top
    )


function draw_labels(
    palette: theme.Theme,
    camera: rl.Camera3D,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
) -> void:
    label(
        camera,
        bounds,
        "CPU",
        rl.Vector3(x = CPU_X, y = 2.0, z = CPU_Z),
        palette.cpu_accent,
    )
    label(
        camera,
        bounds,
        "DDR4",
        rl.Vector3(x = 4.6, y = 2.1, z = RAM_Z),
        palette.mem_accent,
    )
    if snapshot.gpu.valid:
        label(
            camera,
            bounds,
            "GPU",
            rl.Vector3(x = -3.5, y = 1.8, z = GPU_Z),
            palette.proc_accent,
        )
    label(
        camera,
        bounds,
        "PCH",
        rl.Vector3(x = PCH_X, y = 1.55, z = PCH_Z),
        palette.disk_accent,
    )
    label(
        camera,
        bounds,
        "M.2",
        rl.Vector3(x = 0.0, y = 1.15, z = M2_Z),
        palette.disk_accent,
    )
    label(
        camera,
        bounds,
        "LAN",
        rl.Vector3(x = 9.4, y = 1.55, z = -7.3),
        palette.net_accent,
    )
    label(
        camera,
        bounds,
        "ATX",
        rl.Vector3(x = 10.5, y = 1.35, z = -2.0),
        palette.disk_accent,
    )
    label(
        camera,
        bounds,
        "EPS",
        rl.Vector3(x = -9.5, y = 1.25, z = -7.0),
        palette.disk_accent,
    )
    label(
        camera,
        bounds,
        "VRM",
        rl.Vector3(x = -9.0, y = 1.35, z = -0.2),
        palette.warn,
    )


function label(
    camera: rl.Camera3D,
    bounds: rl.Rectangle,
    text_value: str,
    world: rl.Vector3,
    color: rl.Color,
) -> void:
    let screen = rl.get_world_to_screen(world, camera)
    if screen.x < bounds.x + 6.0 or screen.x > bounds.x + bounds.width - 6.0:
        return
    if screen.y < bounds.y + 6.0 or screen.y > bounds.y + bounds.height - 6.0:
        return
    let width = font.measure(font.TextSize.xs, text_value)
    let x = screen.x - width / 2.0
    let y = screen.y
    font.draw(
        font.TextSize.xs, text_value, x + 1.0, y + 1.0, theme.color(0, 0, 0, 190)
    )
    font.draw(font.TextSize.xs, text_value, x, y, color)


function draw_hud(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    snapshot: ref[sample.Snapshot],
    state: ref[State],
    clock: double,
) -> void:
    let panel = layout.rect(bounds.x + 16.0, bounds.y + 16.0, 374.0, 216.0)
    rl.draw_rectangle_rounded(panel, 0.035, 12, theme.dimmed(palette.panel, 226))
    rl.draw_rectangle_rounded_lines_ex(
        panel, 0.035, 12, 1.0, palette.border_bright
    )
    font.draw(
        font.TextSize.sm,
        "VIRTUAL MAINBOARD",
        panel.x + 16.0,
        panel.y + 12.0,
        palette.accent,
    )
    font.draw(
        font.TextSize.xs,
        "live 3D telemetry",
        panel.x + 16.0,
        panel.y + 32.0,
        palette.dim,
    )
    var packet_buffer: str_buffer[48]
    packet_buffer.assign_format(f"#{active_pulse_count(state)} packets")
    draw.text_right(
        font.TextSize.xs,
        packet_buffer.as_str(),
        panel.x + panel.width - 16.0,
        panel.y + 32.0,
        140.0,
        palette.dim,
    )
    let live_x = panel.x + panel.width - 52.0
    let blink = 0.4 + 0.6 * math.abs(math.sin(clock * 2.0))
    rl.draw_circle_v(
        rl.Vector2(x = live_x, y = panel.y + 19.0),
        4.0,
        theme.dimmed(palette.good, ubyte<-int<-(80.0 + 175.0 * blink)),
    )
    font.draw(
        font.TextSize.xs,
        "LIVE",
        live_x + 9.0,
        panel.y + 13.0,
        palette.dim,
    )
    rl.draw_line_ex(
        rl.Vector2(x = panel.x + 16.0, y = panel.y + 52.0),
        rl.Vector2(x = panel.x + panel.width - 16.0, y = panel.y + 52.0),
        1.0,
        palette.border,
    )

    var percent: str_buffer[24]
    var temperature: str_buffer[24]
    var memory_used: str_buffer[24]
    var memory_total: str_buffer[24]
    var value: str_buffer[96]
    format.format_percent(ref_of(percent), snapshot.cpu.total_percent, 1)
    format.format_temperature(ref_of(temperature), snapshot.cpu.temp_c)
    value.assign_format(
        f"#{percent.as_str()}  ·  #{snapshot.cpu.core_count} cores"
    )
    value.append_format(f"  ·  #{temperature.as_str()}")
    hud_row(palette, panel, 62.0, "CPU", value.as_str(), palette.cpu_accent)

    format.format_bytes(ref_of(memory_used), snapshot.memory.used)
    format.format_bytes(ref_of(memory_total), snapshot.memory.total)
    var swap_used: str_buffer[24]
    format.format_bytes(ref_of(swap_used), snapshot.memory.swap_used)
    value.assign_format(
        f"#{memory_used.as_str()} / #{memory_total.as_str()}"
    )
    value.append_format(f"  ·  #{swap_used.as_str()} swap")
    hud_row(palette, panel, 84.0, "MEM", value.as_str(), palette.mem_accent)

    var down: str_buffer[24]
    var up: str_buffer[24]
    var down_rate: double = 0.0
    var up_rate: double = 0.0
    var name: str = "no link"
    match snapshot.network.selected_interface():
        Option.some as payload:
            down_rate = payload.value.rx_rate
            up_rate = payload.value.tx_rate
            name = payload.value.name.as_str()
        Option.none:
            pass
    format.format_rate(ref_of(down), down_rate)
    format.format_rate(ref_of(up), up_rate)
    value.assign_format(
        f"#{name}  ·  ↓ #{down.as_str()}  ·  ↑ #{up.as_str()}"
    )
    hud_row(palette, panel, 106.0, "NET", value.as_str(), palette.net_accent)

    var read_rate: str_buffer[24]
    var write_rate: str_buffer[24]
    format.format_rate(ref_of(read_rate), snapshot.disks.read_rate)
    format.format_rate(ref_of(write_rate), snapshot.disks.write_rate)
    value.assign_format(
        f"R #{read_rate.as_str()}  ·  W #{write_rate.as_str()}"
    )
    value.append_format(f"  ·  #{snapshot.disks.mounts.len()} mounts")
    hud_row(palette, panel, 128.0, "DISK", value.as_str(), palette.disk_accent)

    if snapshot.gpu.valid:
        var gpu_used: str_buffer[24]
        var gpu_total: str_buffer[24]
        format.format_bytes(ref_of(gpu_used), snapshot.gpu.mem_used)
        format.format_bytes(ref_of(gpu_total), snapshot.gpu.mem_total)
        format.format_temperature(ref_of(temperature), snapshot.gpu.temp_c)
        value.assign_format(
            f"#{snapshot.gpu.utilization:.0}%  ·  #{temperature.as_str()}"
        )
        value.append_format(
            f"  ·  #{gpu_used.as_str()}/#{gpu_total.as_str()}"
        )
    else:
        value.assign("not present")
    hud_row(palette, panel, 150.0, "GPU", value.as_str(), palette.proc_accent)

    ## Core heat legend.
    let legend_x = panel.x + 16.0
    let legend_y = panel.y + 186.0
    font.draw(font.TextSize.xs, "CORE HEAT", legend_x, legend_y, palette.muted)
    let bar = layout.rect(legend_x + 82.0, legend_y + 2.0, 180.0, 7.0)
    rl.draw_rectangle_gradient_h(
        int<-bar.x,
        int<-bar.y,
        int<-bar.width,
        int<-bar.height,
        palette.cpu_lo,
        palette.cpu_hi,
    )
    rl.draw_rectangle_lines_ex(bar, 1.0, palette.border)
    font.draw(
        font.TextSize.xs,
        "0",
        bar.x + bar.width + 8.0,
        legend_y,
        palette.dim,
    )
    font.draw(
        font.TextSize.xs,
        "100",
        bar.x + bar.width + 22.0,
        legend_y,
        palette.dim,
    )

    ## Bottom control hint.
    let hint_y = bounds.y + bounds.height - 26.0
    let hint = "drag orbit  ·  wheel zoom  ·  V reset  ·  A auto  ·  M dashboard"
    font.draw(font.TextSize.xs, hint, bounds.x + 20.0, hint_y, palette.dim)


function hud_row(
    palette: theme.Theme,
    panel: rl.Rectangle,
    offset: float,
    label_text: str,
    value_text: str,
    color: rl.Color,
) -> void:
    let y = panel.y + offset
    rl.draw_circle_v(rl.Vector2(x = panel.x + 20.0, y = y + 7.0), 3.0, color)
    font.draw(font.TextSize.xs, label_text, panel.x + 30.0, y, palette.muted)
    draw.text_right(
        font.TextSize.xs,
        value_text,
        panel.x + panel.width - 16.0,
        y,
        panel.width - 110.0,
        palette.text,
    )


function draw_tooltip(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    index: int,
    snapshot: ref[sample.Snapshot],
) -> void:
    let mouse = rl.get_mouse_position()
    var panel = layout.rect(mouse.x + 18.0, mouse.y + 18.0, 300.0, 58.0)
    if panel.x + panel.width > bounds.x + bounds.width - 12.0:
        panel.x = mouse.x - panel.width - 18.0
    if panel.y + panel.height > bounds.y + bounds.height - 12.0:
        panel.y = mouse.y - panel.height - 18.0
    rl.draw_rectangle_rounded(panel, 0.08, 10, theme.dimmed(palette.panel, 238))
    rl.draw_rectangle_rounded_lines_ex(
        panel, 0.08, 10, 1.0, palette.accent
    )
    var title = "? "
    var detail = ""
    match index:
        0:
            title = "CPU"
            var percent: str_buffer[24]
            format.format_percent(ref_of(percent), snapshot.cpu.total_percent, 1)
            var temperature: str_buffer[24]
            format.format_temperature(ref_of(temperature), snapshot.cpu.temp_c)
            var detail_buffer: str_buffer[96]
            detail_buffer.assign_format(
                f"#{snapshot.cpu.core_count} cores"
            )
            detail_buffer.append_format(
                f" · #{percent.as_str()} · #{temperature.as_str()}"
            )
            detail = detail_buffer.as_str()
        1:
            title = "DDR4"
            var used: str_buffer[24]
            var total: str_buffer[24]
            format.format_bytes(ref_of(used), snapshot.memory.used)
            format.format_bytes(ref_of(total), snapshot.memory.total)
            var detail_buffer: str_buffer[96]
            detail_buffer.assign_format(
                f"#{snapshot.memory.used_percent:.0}%"
            )
            detail_buffer.append_format(
                f" · #{used.as_str()} / #{total.as_str()}"
            )
            detail = detail_buffer.as_str()
        2:
            title = "GPU"
            if snapshot.gpu.valid:
                var temperature: str_buffer[24]
                format.format_temperature(ref_of(temperature), snapshot.gpu.temp_c)
                var detail_buffer: str_buffer[96]
                detail_buffer.assign_format(
                    f"#{snapshot.gpu.utilization:.0}%"
                )
                detail_buffer.append_format(
                    f" · #{temperature.as_str()} · #{snapshot.gpu.name.as_str()}"
                )
                detail = detail_buffer.as_str()
            else:
                detail = "PCIe x16 slot"
        3:
            title = "CHIPSET"
            var detail_buffer: str_buffer[96]
            detail_buffer.assign_format(
                f"R #{snapshot.disks.read_rate:.0} B/s · W #{snapshot.disks.write_rate:.0} B/s"
            )
            detail = detail_buffer.as_str()
        4:
            title = "M.2 NVMe"
            detail = "storage traces · live activity"
        5:
            title = "LAN"
            match snapshot.network.selected_interface():
                Option.some as payload:
                    var detail_buffer: str_buffer[96]
                    detail_buffer.assign_format(
                        f"#{payload.value.name.as_str()}"
                    )
                    detail_buffer.append_format(
                        f" · ↓#{payload.value.rx_rate:.0}"
                    )
                    detail_buffer.append_format(
                        f" · ↑#{payload.value.tx_rate:.0}"
                    )
                    detail = detail_buffer.as_str()
                Option.none:
                    detail = "no active interface"
        _:
            detail = ""
    font.draw(font.TextSize.sm, title, panel.x + 12.0, panel.y + 9.0, palette.accent)
    draw.text_fitted(
        font.TextSize.xs,
        detail,
        panel.x + 12.0,
        panel.y + 31.0,
        panel.width - 24.0,
        palette.muted,
    )


function hover_at(camera: rl.Camera3D, bounds: rl.Rectangle) -> Hover:
    let mouse = rl.get_mouse_position()
    if not in_rect(bounds, mouse):
        return Hover(index = -1, box = rl.BoundingBox(
            min = rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
            max = rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
        ))
    let ray = rl.get_screen_to_world_ray(mouse, camera)
    var best = -1
    var best_distance: float = 0.0
    var best_box = rl.BoundingBox(
        min = rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
        max = rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
    )
    var index = 0
    while index < 6:
        let candidate = component_box(index)
        let hit = rl.get_ray_collision_box(ray, candidate)
        if hit.hit and (best < 0 or hit.distance < best_distance):
            best = index
            best_distance = hit.distance
            best_box = candidate
        index += 1
    return Hover(index = best, box = best_box)


function component_box(index: int) -> rl.BoundingBox:
    return match index:
        0: rl.BoundingBox(
            min = rl.Vector3(x = -6.8, y = 0.45, z = -3.0),
            max = rl.Vector3(x = -1.6, y = 1.8, z = 2.0),
        )
        1: rl.BoundingBox(
            min = rl.Vector3(x = 2.0, y = 0.45, z = -3.5),
            max = rl.Vector3(x = 7.2, y = 1.9, z = 2.4),
        )
        2: rl.BoundingBox(
            min = rl.Vector3(x = -8.8, y = 0.45, z = 3.7),
            max = rl.Vector3(x = 1.8, y = 1.6, z = 6.3),
        )
        3: rl.BoundingBox(
            min = rl.Vector3(x = 6.6, y = 0.45, z = 1.6),
            max = rl.Vector3(x = 9.4, y = 1.5, z = 4.4),
        )
        4: rl.BoundingBox(
            min = rl.Vector3(x = -2.6, y = 0.45, z = -7.6),
            max = rl.Vector3(x = 2.6, y = 1.2, z = -5.2),
        )
        _: rl.BoundingBox(
            min = rl.Vector3(x = 7.4, y = 0.45, z = -8.0),
            max = rl.Vector3(x = 10.7, y = 1.8, z = -5.8),
        )


function trace(points: span[rl.Vector3], color: rl.Color) -> void:
    var index: ptr_uint = 0
    while index + 1 < points.len:
        rl.draw_cylinder_ex(
            unsafe: read(points.data + index),
            unsafe: read(points.data + index + 1),
            0.045,
            0.045,
            5,
            color,
        )
        index += 1


function box(
    center: rl.Vector3,
    width: float,
    height: float,
    length: float,
    color: rl.Color,
    edge: rl.Color,
) -> void:
    rl.draw_cube(center, width, height, length, color)
    rl.draw_cube_wires(center, width, height, length, theme.dimmed(edge, 170))


function segment_length(left: rl.Vector3, right: rl.Vector3) -> double:
    let dx = double<-right.x - double<-left.x
    let dy = double<-right.y - double<-left.y
    let dz = double<-right.z - double<-left.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)


function lerp3(left: rl.Vector3, right: rl.Vector3, t: float) -> rl.Vector3:
    return rl.Vector3(
        x = left.x + (right.x - left.x) * t,
        y = left.y + (right.y - left.y) * t,
        z = left.z + (right.z - left.z) * t,
    )


function clamp_float(value: float, low: float, high: float) -> float:
    if value < low:
        return low
    if value > high:
        return high
    return value


function in_rect(bounds: rl.Rectangle, point: rl.Vector2) -> bool:
    let inside_x = point.x >= bounds.x and point.x < bounds.x + bounds.width
    let inside_y = point.y >= bounds.y and point.y < bounds.y + bounds.height
    return inside_x and inside_y

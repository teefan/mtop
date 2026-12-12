## A virtual 3D mainboard made from Raylib primitives.
##
## The board is a stylized X-ray of the machine: a wireframe CPU package with
## one hot die per core, DIMM bars that fill with memory, a PCIe card with
## spinning fans, M.2 sticks, and electric pulses running along the network and
## storage traces.  It reads the same immutable Snapshot as the 2D cards; no
## `/proc` access lives here.

import data.disk as disk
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
const TRACE_RADIUS: float = 0.04
const TRACE_Y: float = BOARD_TOP + 0.115
const POWER_Y: float = BOARD_TOP + 0.025
const DIMM_CHIPS: int = 8
const DIMM_PITCH: float = 0.67
const DIMM_GAUGE_LENGTH: float = 5.2
const DIMM_GAUGE_START: float = 2.6

## Orthogonal trace lanes in the gaps between components.  The memory and I/O
## lanes run north of the DIMM slots, the DMI lane runs south of them, and the
## vertical lanes sit between the socket/VRM and beside the PCH.
const LANE_MEM_N: float = -3.75
const LANE_IO_N: float = -4.05
const LANE_PWR_N: float = -4.35
const LANE_DMI_S: float = 3.05
const LANE_IO_E: float = 8.0
const LANE_PWR_E: float = 9.9
const LANE_PWR_W: float = -7.6
const LANE_SATA_W: float = 9.15
const LANE_FRONT: float = 6.85
const DIMM_SLOT_END: float = -3.4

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
    gpu_load: float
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
            gpu_load = 0.0,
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

        ## The stream updates once a second; ease the die to the new load so the
        ## lane grid does not snap between frames.
        let target_load = recent_gpu_load(snapshot)
        var ease = step * 3.0
        if ease > 1.0:
            ease = 1.0
        this.gpu_load += (target_load - this.gpu_load) * ease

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


## A short window keeps the die from chasing a single one-second spike.  The
## history is pushed once per GPU refresh, not once per frame.
function recent_gpu_load(snapshot: ref[sample.Snapshot]) -> float:
    let count = snapshot.gpu.utilization_history.len()
    if count == 0:
        return snapshot.gpu.utilization
    var total: double = 0.0
    var samples: ptr_uint = 0
    var index = if count > 4: count - 4 else: 0
    while index < count:
        total += double<-snapshot.gpu.utilization_history.at(index)
        samples += 1
        index += 1
    if samples == 0:
        return snapshot.gpu.utilization
    return float<-(total / double<-samples)


## 0..32 lanes for the aggregate SM-activity grid.  The lane layout is a
## schematic; the count is the driver's aggregate utilization.
public function gpu_lane_fill(utilization: float) -> float:
    return clamp_float(utilization, 0.0, 100.0) / 100.0 * 32.0


## 0..1 fill for one memory package.  Eight packages per face are filled in
## order, so their sum is the system-wide used ratio.
public function chip_fill(used: float, index: int, chips: int) -> float:
    if chips <= 0 or index < 0 or index >= chips:
        return 0.0
    let units = clamp_float(used, 0.0, 1.0) * float<-chips
    return clamp_float(units - float<-index, 0.0, 1.0)


## Fraction of VRAM in use.  The driver reports aggregate used/total; there is
## no per-package VRAM counter.
public function vram_fraction(used: ulong, total: ulong) -> float:
    if total == 0:
        return 0.0
    return clamp_float(float<-used / float<-total, 0.0, 1.0)


## Offset of memory package `index` from the module center along its length.
## Packages are centered on the PCB and share one pitch, so the first and last
## leave the same margin at each end of the module.
public function dimm_chip_offset(index: int, chips: int) -> float:
    if chips <= 0 or index < 0 or index >= chips:
        return 0.0
    let center = float<-(chips - 1) / 2.0
    return (center - float<-index) * DIMM_PITCH


## 0..4 illuminated power segments for `watts` out of `limit`.
public function power_segments(watts: float, limit: float) -> int:
    if watts <= 0.0 or limit <= 0.0:
        return 0
    let fraction = watts / limit
    if fraction >= 1.0:
        return 4
    var segments = int<-(fraction * 4.0)
    if float<-segments < fraction * 4.0:
        segments += 1
    if segments < 1:
        segments = 1
    if segments > 4:
        segments = 4
    return segments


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


## The routing rule: every segment is horizontal or vertical, so a trace never
## cuts diagonally across the board.
function trace_segment_orthogonal(
    left: rl.Vector3,
    right: rl.Vector3,
) -> bool:
    var dx = right.x - left.x
    var dz = right.z - left.z
    if dx < 0.0:
        dx = -dx
    if dz < 0.0:
        dz = -dz
    return dx < 0.0001 or dz < 0.0001


public function path_is_orthogonal(points: span[rl.Vector3]) -> bool:
    var index: ptr_uint = 0
    while index + 1 < points.len:
        if not trace_segment_orthogonal(
            unsafe: read(points.data + index),
            unsafe: read(points.data + index + 1),
        ):
            return false
        index += 1
    return true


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

    rl.begin_mode_3d(camera)
    draw_floor(palette)
    draw_board(palette)
    draw_traces(palette, snapshot)
    draw_cpu(palette, snapshot, clock)
    draw_memory(palette, snapshot, clock)
    draw_gpu(palette, snapshot, state, clock)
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


function trace_at(x: float, z: float) -> rl.Vector3:
    return rl.Vector3(x = x, y = TRACE_Y, z = z)


function power_at(x: float, z: float) -> rl.Vector3:
    return rl.Vector3(x = x, y = POWER_Y, z = z)


function draw_traces(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
) -> void:
    let brass = theme.dimmed(palette.disk_accent, 145)
    let cpu_bus = theme.dimmed(palette.cpu_accent, 120)
    let power = theme.dimmed(palette.warn, 135)

    ## Match the real slot count and pitch so the branches always land on the
    ## modules the memory scene draws.
    let inventory = snapshot.memory.inventory
    let layout = dimm_layout(inventory.known, inventory.slots)
    let last_x = layout.start_x + layout.pitch * float<-(layout.slots - 1)

    ## CPU -> DIMMs: drop from the north edge of the socket, run east, then
    ## branch into each slot end.  The channel runs between the DIMMs and the
    ## M.2/NIC row.
    let memory_bus: array[rl.Vector3, 3] = (
        trace_at(CPU_X, -2.9),
        trace_at(CPU_X, LANE_MEM_N),
        trace_at(last_x, LANE_MEM_N),
    )
    trace(memory_bus.as_span(), cpu_bus)
    var slot: int = 0
    while slot < layout.slots:
        let x = layout.start_x + float<-slot * layout.pitch
        let branch: array[rl.Vector3, 2] = (
            trace_at(x, LANE_MEM_N),
            trace_at(x, DIMM_SLOT_END),
        )
        trace(branch.as_span(), brass)
        slot += 1

    ## CPU -> PCH: the south channel between the DIMMs/CPU and the GPU/PCH.
    let pch_bus: array[rl.Vector3, 3] = (
        trace_at(-2.6, 1.9),
        trace_at(-2.6, LANE_DMI_S),
        trace_at(6.8, LANE_DMI_S),
    )
    trace(pch_bus.as_span(), brass)

    ## CPU -> GPU: two straight PCIe lanes that disappear under the card edge.
    let pcie_a: array[rl.Vector3, 2] = (
        trace_at(-5.2, 1.9),
        trace_at(-5.2, 5.0),
    )
    let pcie_b: array[rl.Vector3, 2] = (
        trace_at(-4.0, 1.9),
        trace_at(-4.0, 5.0),
    )
    trace(pcie_a.as_span(), cpu_bus)
    trace(pcie_b.as_span(), cpu_bus)

    ## PCH -> M.2: north beside the DIMM bank, west on the I/O lane, then into
    ## the connector end of each M.2 slot.
    let m2_bus: array[rl.Vector3, 4] = (
        trace_at(LANE_IO_E, 1.8),
        trace_at(LANE_IO_E, LANE_IO_N),
        trace_at(2.8, LANE_IO_N),
        trace_at(2.8, -6.2),
    )
    trace(m2_bus.as_span(), brass)
    let m2_slot_a: array[rl.Vector3, 2] = (
        trace_at(2.8, -4.95),
        trace_at(2.45, -4.95),
    )
    let m2_slot_b: array[rl.Vector3, 2] = (
        trace_at(2.8, -6.2),
        trace_at(2.45, -6.2),
    )
    trace(m2_slot_a.as_span(), brass)
    trace(m2_slot_b.as_span(), brass)

    ## PCH -> SATA: down the west shoulder of the cages, one stub per bay.
    let sata_bus: array[rl.Vector3, 4] = (
        trace_at(8.0, 4.2),
        trace_at(8.0, 4.45),
        trace_at(LANE_SATA_W, 4.45),
        trace_at(LANE_SATA_W, 6.1),
    )
    trace(sata_bus.as_span(), brass)
    let sata_a: array[rl.Vector3, 2] = (
        trace_at(LANE_SATA_W, 4.8),
        trace_at(9.34, 4.8),
    )
    let sata_b: array[rl.Vector3, 2] = (
        trace_at(LANE_SATA_W, 6.1),
        trace_at(9.34, 6.1),
    )
    trace(sata_a.as_span(), brass)
    trace(sata_b.as_span(), brass)

    ## PCH -> front panel: south of the PCH, then west above the headers.
    let front_bus: array[rl.Vector3, 4] = (
        trace_at(7.4, 4.2),
        trace_at(7.4, LANE_FRONT),
        trace_at(4.6, LANE_FRONT),
        trace_at(4.6, 6.925),
    )
    trace(front_bus.as_span(), brass)
    let front_b: array[rl.Vector3, 2] = (
        trace_at(7.0, LANE_FRONT),
        trace_at(7.0, 6.925),
    )
    trace(front_b.as_span(), brass)

    ## ATX -> VRM/CPU: north up the east edge, west on the power lane, then
    ## down the gap between the VRM and the socket.
    let atx_bus: array[rl.Vector3, 5] = (
        power_at(10.1, -2.0),
        power_at(LANE_PWR_E, -2.0),
        power_at(LANE_PWR_E, LANE_PWR_N),
        power_at(LANE_PWR_W, LANE_PWR_N),
        power_at(LANE_PWR_W, 0.4),
    )
    trace(atx_bus.as_span(), power)
    let vrm_a: array[rl.Vector3, 2] = (
        power_at(LANE_PWR_W, -1.8),
        power_at(-8.4, -1.8),
    )
    let cpu_a: array[rl.Vector3, 2] = (
        power_at(LANE_PWR_W, -1.8),
        power_at(-6.6, -1.8),
    )
    let vrm_b: array[rl.Vector3, 2] = (
        power_at(LANE_PWR_W, 0.4),
        power_at(-8.4, 0.4),
    )
    trace(vrm_a.as_span(), power)
    trace(cpu_a.as_span(), power)
    trace(vrm_b.as_span(), power)

    ## EPS -> VRM: a straight drop along the VRM's west shoulder.
    let eps_bus: array[rl.Vector3, 3] = (
        power_at(-9.5, -6.15),
        power_at(-9.0, -6.15),
        power_at(-9.0, -2.8),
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


struct DimmLayout:
    slots: int
    pitch: float
    start_x: float


## Four wide slots by default; the udev DMI record can raise it to eight dense
## server slots.  Empty or absent inventory keeps the schematic.
function dimm_layout(known: bool, slot_count: int) -> DimmLayout:
    var slots: int = 4
    if known and slot_count > 0:
        slots = slot_count
    if slots < 1:
        slots = 1
    if slots > 8:
        slots = 8
    var pitch = 1.45
    if slots > 4:
        pitch = 0.72
    let start_x = 4.6 - pitch * float<-(slots - 1) / 2.0
    return DimmLayout(slots = slots, pitch = pitch, start_x = start_x)


struct DimmGeometry:
    body_width: float
    top_width: float
    notch_width: float


function draw_memory(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    ## The fill is the system-wide used ratio: DRAM pages interleave across
    ## channels, so a per-stick used figure would be fiction.  The module count
    ## and empty sockets are real, read from the udev DMI record.
    let used = clamp_float(snapshot.memory.used_percent / 100.0, 0.0, 1.0)
    let inventory = snapshot.memory.inventory
    let layout = dimm_layout(inventory.known, inventory.slots)
    var geometry = DimmGeometry(
        body_width = 0.40,
        top_width = 0.46,
        notch_width = 0.56,
    )
    var slot_width = 0.62
    if layout.slots > 4:
        slot_width = 0.50
        geometry = DimmGeometry(
            body_width = 0.32,
            top_width = 0.38,
            notch_width = 0.44,
        )
    var slot: int = 0
    while slot < layout.slots:
        let x = layout.start_x + float<-slot * layout.pitch
        var populated = true
        if inventory.known:
            populated = false
            if slot < int<-inventory.dimms.len():
                match inventory.dimms.at(ptr_uint<-slot):
                    Option.some as payload:
                        populated = payload.value.size > 0
                    Option.none:
                        pass
        box(
            rl.Vector3(x = x, y = BOARD_TOP + 0.09, z = RAM_Z),
            slot_width,
            0.18,
            5.8,
            palette.panel_alt,
            palette.border,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.20, z = RAM_Z - 2.9),
            slot_width + 0.10,
            0.18,
            0.24,
            palette.muted,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.20, z = RAM_Z + 2.9),
            slot_width + 0.10,
            0.18,
            0.24,
            palette.muted,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.105, z = RAM_Z),
            geometry.top_width,
            0.045,
            5.5,
            theme.dimmed(palette.disk_accent, 205),
        )
        if populated:
            draw_dimm(palette, x, slot, used, clock, geometry)
        else:
            ## An empty socket: dark cavity plus the retention clips.
            rl.draw_cube(
                rl.Vector3(x = x, y = BOARD_TOP + 0.18, z = RAM_Z),
                geometry.body_width * 0.80,
                0.04,
                5.20,
                palette.bg,
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = BOARD_TOP + 0.24, z = RAM_Z - 2.60),
                geometry.top_width,
                0.03,
                0.08,
                theme.dimmed(palette.border, 120),
            )
            rl.draw_cube(
                rl.Vector3(x = x, y = BOARD_TOP + 0.24, z = RAM_Z + 2.60),
                geometry.top_width,
                0.03,
                0.08,
                theme.dimmed(palette.border, 120),
            )
        slot += 1


function draw_dimm(
    palette: theme.Theme,
    x: float,
    slot: int,
    used: float,
    clock: double,
    geometry: DimmGeometry,
) -> void:
    let body_height: float = 1.34
    let body_bottom = BOARD_TOP + 0.14
    let body_y = body_bottom + body_height / 2.0
    let body_top = body_bottom + body_height
    let body_color = theme.mix(palette.panel_alt, palette.border_bright, 0.35)
    ## The PCB.  The memory packages on both faces carry the fill; see
    ## `draw_dimm_chip`.
    rl.draw_cube(
        rl.Vector3(x = x, y = body_y, z = RAM_Z),
        geometry.body_width,
        body_height,
        5.36,
        body_color,
    )
    let pulse = float<-(0.85 + 0.15 * math.sin(clock * 2.0 + double<-slot))
    let fill = theme.mix(palette.mem_cached, palette.mem_used, 0.85)
    let chip_color = theme.mix(fill, palette.text, 0.05 * pulse)
    ## Eight packages per face.  The first `used × 8` packages are full or
    ## partial, so the row's fill sums to the system-wide used ratio.
    var chip: int = 0
    while chip < DIMM_CHIPS:
        let chip_z = RAM_Z + dimm_chip_offset(chip, DIMM_CHIPS)
        let fraction = chip_fill(used, chip, DIMM_CHIPS)
        draw_dimm_chip(
            palette,
            x,
            body_y,
            geometry,
            chip_z,
            fraction,
            chip_color,
        )
        chip += 1
    ## A thin top gauge keeps the total readable from above; the package
    ## windows carry the detail from the broad faces.  Both start at the near
    ## end so the default camera sees the filled packages first.
    let gauge_length = DIMM_GAUGE_LENGTH * used
    if gauge_length > 0.02:
        rl.draw_cube(
            rl.Vector3(
                x = x,
                y = body_top + 0.07,
                z = RAM_Z + DIMM_GAUGE_START - gauge_length / 2.0,
            ),
            0.06,
            0.02,
            gauge_length,
            chip_color,
        )
        rl.draw_cube(
            rl.Vector3(
                x = x,
                y = body_top + 0.082,
                z = RAM_Z + DIMM_GAUGE_START - gauge_length,
            ),
            0.02,
            0.012,
            0.03,
            theme.mix(chip_color, palette.text, 0.30 + 0.10 * pulse),
        )
    rl.draw_cube(
        rl.Vector3(x = x, y = body_top + 0.02, z = RAM_Z),
        geometry.top_width,
        0.06,
        5.42,
        theme.mix(palette.panel_alt, palette.muted, 0.62),
    )
    rl.draw_cube(
        rl.Vector3(x = x, y = body_top + 0.06, z = RAM_Z - 2.62),
        geometry.top_width - 0.02,
        0.02,
        0.10,
        theme.dimmed(palette.mem_accent, 220),
    )
    ## The keying notch in the contact edge.
    rl.draw_cube(
        rl.Vector3(x = x, y = body_bottom + 0.08, z = RAM_Z),
        geometry.notch_width,
        0.12,
        0.22,
        palette.bg,
    )


function draw_dimm_chip(
    palette: theme.Theme,
    x: float,
    body_y: float,
    geometry: DimmGeometry,
    chip_z: float,
    fraction: float,
    fill_color: rl.Color,
) -> void:
    let chip_height: float = 0.68
    let chip_length: float = 0.50
    let window_height: float = 0.46
    let window_length: float = 0.30
    let face = geometry.body_width / 2.0 + 0.028
    let sides: array[int, 2] = (1, -1)
    var index: ptr_uint = 0
    while index < 2:
        let side = sides[index]
        let chip_x = x + float<-side * face
        rl.draw_cube(
            rl.Vector3(x = chip_x, y = body_y, z = chip_z),
            0.05,
            chip_height,
            chip_length,
            theme.mix(palette.panel_alt, palette.muted, 0.32),
        )
        let window_x = x + float<-side * (face + 0.029)
        rl.draw_cube(
            rl.Vector3(x = window_x, y = body_y, z = chip_z),
            0.006,
            window_height,
            window_length,
            palette.bg,
        )
        let fill_height = window_height * fraction
        if fill_height > 0.005:
            let bottom = body_y - window_height / 2.0
            rl.draw_cube(
                rl.Vector3(
                    x = window_x + float<-side * 0.008,
                    y = bottom + fill_height / 2.0,
                    z = chip_z,
                ),
                0.008,
                fill_height,
                window_length * 0.82,
                fill_color,
            )
            rl.draw_cube(
                rl.Vector3(
                    x = window_x + float<-side * 0.018,
                    y = bottom + fill_height,
                    z = chip_z,
                ),
                0.010,
                0.018,
                window_length * 0.86,
                theme.mix(fill_color, palette.text, 0.32),
            )
        index += 1


function draw_gpu(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    state: ref[State],
    clock: double,
) -> void:
    ## The slot stays visible even when no card is installed.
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
    let die_x = card_x
    let die_z = GPU_Z - 0.18
    let utilization = state.gpu_load
    let glow = theme.mix(palette.proc_accent, theme.heat(palette, utilization), 0.45)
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

    ## The die is the X-ray core: a dark substrate, 32 aggregate SM lanes, and
    ## a wireframe lid.  The lane pattern is schematic; the lit count is the
    ## real aggregate utilization reported by the driver.
    box(
        rl.Vector3(x = die_x, y = BOARD_TOP + 0.675, z = die_z),
        2.16,
        0.11,
        1.06,
        theme.mix(palette.panel, palette.proc_accent, 0.10),
        theme.dimmed(palette.proc_accent, 185),
    )
    let lane_y = BOARD_TOP + 0.745
    let fill = gpu_lane_fill(utilization)
    var lane: int = 0
    while lane < 32:
        let column = lane % 8
        let row = lane / 8
        let x = die_x - 0.84 + float<-column * 0.24
        let z = die_z - 0.345 + float<-row * 0.23
        let lit = float<-lane < fill
        let partial = clamp_float(fill - float<-lane, 0.0, 1.0)
        var color = theme.mix(palette.panel_alt, palette.proc_accent, 0.10)
        if lit:
            let wave = float<-(0.82 + 0.18 * math.sin(
                clock * 3.2 - double<-column * 0.8
            ))
            color = theme.mix(
                palette.proc_accent, palette.text, 0.18 + 0.20 * wave
            )
        else if partial > 0.01:
            color = theme.mix(palette.panel_alt, palette.proc_accent, 0.5 * partial)
        rl.draw_cube(
            rl.Vector3(x = x, y = lane_y, z = z),
            0.17,
            0.03,
            0.16,
            color,
        )
        lane += 1
    let lid_y = BOARD_TOP + 0.86
    rl.draw_cube_wires(
        rl.Vector3(x = die_x, y = lid_y, z = die_z),
        2.30,
        0.16,
        1.14,
        theme.dimmed(palette.proc_accent, 120),
    )
    let posts: array[rl.Vector3, 4] = (
        rl.Vector3(x = die_x - 1.02, y = BOARD_TOP + 0.79, z = die_z - 0.48),
        rl.Vector3(x = die_x + 1.02, y = BOARD_TOP + 0.79, z = die_z - 0.48),
        rl.Vector3(x = die_x - 1.02, y = BOARD_TOP + 0.79, z = die_z + 0.48),
        rl.Vector3(x = die_x + 1.02, y = BOARD_TOP + 0.79, z = die_z + 0.48),
    )
    var post: int = 0
    while post < 4:
        rl.draw_cylinder(posts[post], 0.025, 0.025, 0.13, 6, palette.proc_accent)
        post += 1

    ## Eight VRAM packages.  The capacity fill is `mem_used / mem_total` (an
    ## aggregate: the driver exposes no per-package counter, and VRAM pages
    ## interleave across the packages), while the package tint still tracks
    ## memory-interface activity.  A card that hides `utilization.memory`
    ## keeps the capacity fill and a dimmer activity fallback.
    var mem_level = 0.0
    if snapshot.gpu.mem_utilization >= 0.0:
        mem_level = clamp_float(snapshot.gpu.mem_utilization / 100.0, 0.0, 1.0)
    else if snapshot.gpu.mem_total > 0:
        mem_level = clamp_float(
            float<-snapshot.gpu.mem_used / float<-snapshot.gpu.mem_total, 0.0, 1.0
        )
    var vram_used = 0.0
    if snapshot.gpu.mem_total > 0:
        vram_used = vram_fraction(snapshot.gpu.mem_used, snapshot.gpu.mem_total)
    let chip_base = theme.mix(
        palette.panel_alt, palette.mem_cached, 0.22 + 0.52 * mem_level
    )
    let vram_color = theme.mix(palette.mem_cached, palette.mem_used, vram_used)
    let block_y = BOARD_TOP + 0.695
    let block_z = GPU_Z + 0.72
    var chip: int = 0
    while chip < 8:
        var x = 0.0
        if chip < 4:
            x = -8.35 + float<-chip * 0.60
        else:
            x = float<-(chip - 4) * 0.50
        rl.draw_cube(
            rl.Vector3(x = x, y = block_y, z = block_z),
            0.42,
            0.16,
            0.30,
            chip_base,
        )
        ## A dark window on the card-facing edge carries a secondary fill.
        ## The eight packages form one capacity ladder, like the DIMM packages:
        ## the driver exposes no per-package VRAM counter.
        let window_z = block_z + 0.155
        rl.draw_cube(
            rl.Vector3(x = x, y = block_y, z = window_z),
            0.30,
            0.10,
            0.008,
            palette.bg,
        )
        let fraction = chip_fill(vram_used, chip, 8)
        let fill_height = 0.10 * fraction
        if fill_height > 0.005:
            let bottom = block_y - 0.05
            rl.draw_cube(
                rl.Vector3(
                    x = x,
                    y = bottom + fill_height / 2.0,
                    z = window_z + 0.010,
                ),
                0.28,
                fill_height,
                0.010,
                vram_color,
            )
            rl.draw_cube(
                rl.Vector3(
                    x = x,
                    y = bottom + fill_height,
                    z = window_z + 0.024,
                ),
                0.30,
                0.012,
                0.012,
                theme.mix(vram_color, palette.text, 0.35),
            )
        ## A recessed top window carries the clearest capacity bar: used
        ## packages fill from the left, so low usage is still visible.
        let cap_color = theme.mix(chip_base, palette.text, 0.08)
        rl.draw_cube(
            rl.Vector3(x = x, y = block_y + 0.088, z = block_z),
            0.36,
            0.014,
            0.20,
            cap_color,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = block_y + 0.100, z = block_z),
            0.32,
            0.008,
            0.16,
            palette.bg,
        )
        let bar_length = 0.30 * fraction
        if bar_length > 0.004:
            rl.draw_cube(
                rl.Vector3(
                    x = x - 0.15 + bar_length / 2.0,
                    y = block_y + 0.108,
                    z = block_z,
                ),
                bar_length,
                0.006,
                0.14,
                vram_color,
            )
        chip += 1

    ## NVENC/NVDEC sit by the bracket; they are separate silicon from the SM
    ## array and light only when the driver reports their own utilization.
    var enc_level = 0.0
    if snapshot.gpu.encoder >= 0.0:
        enc_level = clamp_float(snapshot.gpu.encoder / 100.0, 0.0, 1.0)
    var enc_color = theme.dimmed(palette.panel_alt, 220)
    if snapshot.gpu.encoder >= 0.0:
        enc_color = theme.mix(palette.panel_alt, palette.warn, 0.22 + 0.68 * enc_level)
    rl.draw_cube(
        rl.Vector3(x = -8.30, y = BOARD_TOP + 0.665, z = GPU_Z - 0.95),
        0.40,
        0.035,
        0.24,
        enc_color,
    )
    var dec_level = 0.0
    if snapshot.gpu.decoder >= 0.0:
        dec_level = clamp_float(snapshot.gpu.decoder / 100.0, 0.0, 1.0)
    var dec_color = theme.dimmed(palette.panel_alt, 220)
    if snapshot.gpu.decoder >= 0.0:
        dec_color = theme.mix(palette.panel_alt, palette.good, 0.22 + 0.68 * dec_level)
    rl.draw_cube(
        rl.Vector3(x = -7.78, y = BOARD_TOP + 0.665, z = GPU_Z - 0.95),
        0.40,
        0.035,
        0.24,
        dec_color,
    )

    ## The 8-pin block and a four-segment board-power bar.  A card that hides
    ## `power.draw` simply leaves the segments dark.
    var connector: int = 0
    while connector < 2:
        let x = 0.95 + float<-connector * 0.52
        box(
            rl.Vector3(x = x, y = BOARD_TOP + 0.70, z = GPU_Z + 1.02),
            0.44,
            0.16,
            0.20,
            palette.panel_alt,
            palette.disk_accent,
        )
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.785, z = GPU_Z + 1.00),
            0.30,
            0.02,
            0.10,
            palette.disk_accent,
        )
        connector += 1
    let lit_segments = power_segments(
        snapshot.gpu.power_w, snapshot.gpu.power_limit_w
    )
    var segment: int = 0
    while segment < 4:
        var segment_color = theme.dimmed(palette.border, 120)
        if segment < lit_segments:
            if segment < 2:
                segment_color = palette.good
            else if segment < 3:
                segment_color = palette.warn
            else:
                segment_color = palette.bad
        rl.draw_cube(
            rl.Vector3(
                x = 1.64,
                y = BOARD_TOP + 0.655,
                z = GPU_Z - 0.05 + float<-segment * 0.15,
            ),
            0.08,
            0.03,
            0.12,
            segment_color,
        )
        segment += 1

    ## Fans follow the measured fan percentage.  Zero is a real zero-fan stop,
    ## not a reason to invent a speed; a card without the field falls back to a
    ## utilization curve.
    var fan_spin: double = 0.0
    if snapshot.gpu.fan_percent >= 0.0:
        if snapshot.gpu.fan_percent > 0.5:
            fan_spin = 1.4 + double<-snapshot.gpu.fan_percent * 0.09
    else:
        fan_spin = 2.2 + double<-utilization * 0.13
    var blade_color = theme.mix(glow, palette.text, 0.42)
    if fan_spin == 0.0:
        blade_color = theme.dimmed(blade_color, 130)
    var fan: int = 0
    while fan < 2:
        let fan_x = card_x - 2.2 + float<-fan * 4.4
        draw_fan(
            palette,
            rl.Vector3(x = fan_x, y = BOARD_TOP + 0.67, z = GPU_Z),
            0.92,
            clock * fan_spin + double<-fan * 1.4,
            blade_color,
        )
        fan += 1


function draw_storage(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    draw_m2_slots(palette, snapshot, clock)
    draw_sata_cage(palette, snapshot, clock)
    draw_usb_drives(palette, snapshot, clock)


function draw_m2_slots(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    let activity = float<-clamp_float(
        float<-(snapshot.disks.read_rate + snapshot.disks.write_rate) / 65536.0,
        0.0,
        100.0,
    )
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
        let index = find_drive_kind(
            ref_of(snapshot.disks), disk.DriveKind.nvme, slot
        )
        if index >= 0:
            match snapshot.disks.drives.at(ptr_uint<-index):
                Option.some as payload:
                    draw_m2_stick(
                        palette, payload.value, z, clock, slot, activity
                    )
                Option.none:
                    pass
        else:
            ## Empty M.2 connector: a dark socket with no stick.
            rl.draw_cube(
                rl.Vector3(x = 2.10, y = BOARD_TOP + 0.18, z = z),
                0.36,
                0.08,
                0.30,
                theme.dimmed(palette.border, 120),
            )
        slot += 1


function draw_m2_stick(
    palette: theme.Theme,
    drive: disk.Drive,
    z: float,
    clock: double,
    slot: int,
    activity_percent: float,
) -> void:
    let stick_y = BOARD_TOP + 0.21
    box(
        rl.Vector3(x = 0.0, y = stick_y, z = z),
        4.4,
        0.12,
        0.38,
        theme.mix(palette.panel, palette.disk_accent, 0.14),
        palette.disk_accent,
    )
    ## A recessed capacity window along the PCB: the bright part is what is
    ## used, so the stick reads like a small gauge, not a decorative slab.
    let window_y = stick_y + 0.07
    rl.draw_cube(
        rl.Vector3(x = 0.0, y = window_y, z = z),
        3.9,
        0.015,
        0.20,
        theme.dimmed(palette.bg, 235),
    )
    let fraction = clamp_float(drive.used_percent / 100.0, 0.0, 1.0)
    let fill_width = 3.9 * fraction
    if fill_width > 0.02:
        rl.draw_cube(
            rl.Vector3(x = -1.95 + fill_width / 2.0, y = window_y + 0.01, z = z),
            fill_width,
            0.02,
            0.14,
            drive_fill_color(palette, fraction * 100.0),
        )
    let activity = theme.heat(palette, activity_percent)
    let blink = 0.55 + 0.45 * math.sin(clock * 7.0 + double<-slot * 2.0)
    rl.draw_sphere(
        rl.Vector3(x = 2.25, y = stick_y + 0.06, z = z),
        0.06,
        theme.dimmed(activity, ubyte<-int<-(75.0 + 180.0 * blink)),
    )


function draw_sata_cage(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    var bay: int = 0
    while bay < 2:
        let z = 4.80 + float<-bay * 1.30
        let index = find_drive_kind(
            ref_of(snapshot.disks), disk.DriveKind.sata, bay
        )
        var connected = false
        var fraction = 0.0
        if index >= 0:
            match snapshot.disks.drives.at(ptr_uint<-index):
                Option.some as payload:
                    connected = true
                    fraction = clamp_float(
                        payload.value.used_percent / 100.0, 0.0, 1.0
                    )
                Option.none:
                    pass
        draw_drive_cage(
            palette,
            rl.Vector3(x = 9.65, y = BOARD_TOP + 0.46, z = z),
            0.62,
            0.86,
            1.10,
            fraction,
            connected,
            palette.disk_accent,
            clock,
        )
        bay += 1


function draw_usb_drives(
    palette: theme.Theme,
    snapshot: ref[sample.Snapshot],
    clock: double,
) -> void:
    var count = drive_count(ref_of(snapshot.disks), disk.DriveKind.usb)
    var shown = count
    if shown > 3:
        shown = 3
    if shown < 1:
        ## Keep the front USB dock visible when nothing is plugged in.
        draw_drive_cage(
            palette,
            rl.Vector3(x = 0.0, y = BOARD_TOP + 0.19, z = 7.00),
            1.05,
            0.34,
            0.72,
            0.0,
            false,
            palette.net_accent,
            clock,
        )
        return
    let start_x = -float<-(shown - 1) * 1.50 / 2.0
    var slot: int = 0
    while slot < shown:
        let x = start_x + float<-slot * 1.50
        let index = find_drive_kind(
            ref_of(snapshot.disks), disk.DriveKind.usb, slot
        )
        var fraction = 0.0
        if index >= 0:
            match snapshot.disks.drives.at(ptr_uint<-index):
                Option.some as payload:
                    fraction = clamp_float(
                        payload.value.used_percent / 100.0, 0.0, 1.0
                    )
                Option.none:
                    pass
        draw_drive_cage(
            palette,
            rl.Vector3(x = x, y = BOARD_TOP + 0.19, z = 7.00),
            1.05,
            0.34,
            0.72,
            fraction,
            true,
            palette.net_accent,
            clock,
        )
        ## USB port on the back edge of the enclosure.
        rl.draw_cube(
            rl.Vector3(x = x, y = BOARD_TOP + 0.14, z = 7.38),
            0.24,
            0.10,
            0.06,
            theme.dimmed(palette.net_accent, 220),
        )
        slot += 1
    ## Front-panel USB header link: one straight run to the header edge.
    let cable: array[rl.Vector3, 2] = (
        rl.Vector3(
            x = start_x + float<-(shown - 1) * 1.50 + 0.525,
            y = TRACE_Y,
            z = 7.00,
        ),
        rl.Vector3(x = 3.85, y = TRACE_Y, z = 7.00),
    )
    trace(cable.as_span(), theme.dimmed(palette.net_accent, 120))


function draw_drive_cage(
    palette: theme.Theme,
    center: rl.Vector3,
    width: float,
    height: float,
    depth: float,
    fraction: float,
    connected: bool,
    accent: rl.Color,
    clock: double,
) -> void:
    let bottom = center.y - height / 2.0
    ## A wireframe cage rather than a solid shell: the fill block inside is the
    ## point, and it stays visible from every camera angle.
    rl.draw_cube(
        rl.Vector3(x = center.x, y = bottom, z = center.z),
        width,
        0.04,
        depth,
        theme.dimmed(palette.panel_alt, 235),
    )
    rl.draw_cube_wires(center, width, height, depth, theme.dimmed(accent, 170))
    if connected:
        let fill_height = (height - 0.12) * clamp_float(fraction, 0.0, 1.0)
        if fill_height > 0.01:
            let fill = drive_fill_color(palette, fraction * 100.0)
            let fill_y = bottom + 0.04 + fill_height / 2.0
            rl.draw_cube(
                rl.Vector3(x = center.x, y = fill_y, z = center.z),
                width * 0.78,
                fill_height,
                depth * 0.78,
                fill,
            )
            rl.draw_cube(
                rl.Vector3(
                    x = center.x,
                    y = bottom + 0.04 + fill_height,
                    z = center.z,
                ),
                width * 0.82,
                0.025,
                depth * 0.82,
                theme.mix(fill, palette.text, 0.35),
            )
        let blink = 0.55 + 0.45 * math.sin(
            clock * 5.0 + double<-center.z * 2.0
        )
        rl.draw_sphere(
            rl.Vector3(
                x = center.x + width / 2.0 - 0.06,
                y = center.y + height / 2.0 - 0.06,
                z = center.z + depth / 2.0 - 0.06,
            ),
            0.035,
            theme.dimmed(accent, ubyte<-int<-(70.0 + 170.0 * blink)),
        )
    else:
        rl.draw_cube(
            rl.Vector3(x = center.x, y = bottom + 0.12, z = center.z),
            width * 0.72,
            0.08,
            depth * 0.72,
            palette.bg,
        )


function drive_fill_color(palette: theme.Theme, percent: float) -> rl.Color:
    if percent >= 92.0:
        return palette.bad
    if percent >= 80.0:
        return palette.warn
    return palette.disk_accent


function find_drive_kind(
    disks: ref[disk.DiskState],
    kind: disk.DriveKind,
    ordinal: int,
) -> int:
    var seen: int = 0
    var index: ptr_uint = 0
    while index < disks.drives.len():
        match disks.drives.at(index):
            Option.some as payload:
                if payload.value.kind == kind:
                    if seen == ordinal:
                        return int<-index
                    seen += 1
            Option.none:
                pass
        index += 1
    return -1


function drive_count(disks: ref[disk.DiskState], kind: disk.DriveKind) -> int:
    var count: int = 0
    var index: ptr_uint = 0
    while index < disks.drives.len():
        match disks.drives.at(index):
            Option.some as payload:
                if payload.value.kind == kind:
                    count += 1
            Option.none:
                pass
        index += 1
    return count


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
    trace(net_path().as_span(), theme.dimmed(palette.net_accent, 105))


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
    ## A tower-style CPU fan east of the socket.  The open frame and ring keep
    ## the core heat map readable, and a short bracket ties it to the socket.
    let cpu_speed = 1.2 + double<-clamp_float(temperature - 30.0, 0.0, 60.0) * 0.07
    draw_fan_vertical(
        palette,
        rl.Vector3(x = -0.8, y = BOARD_TOP + 0.74, z = CPU_Z),
        0.68,
        clock * cpu_speed,
        palette.cpu_accent,
    )
    rl.draw_cube(
        rl.Vector3(x = -1.325, y = BOARD_TOP + 0.44, z = CPU_Z),
        0.95,
        0.08,
        0.12,
        theme.dimmed(palette.panel_alt, 235),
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
        let blade_tint = theme.dimmed(blade_color, 155)
        let face_up = hub.y + 0.003
        let face_down = hub.y - 0.003
        rl.draw_triangle_3d(
            rl.Vector3(x = hub.x, y = face_up, z = hub.z),
            rl.Vector3(x = leading.x, y = face_up, z = leading.z),
            rl.Vector3(x = trailing.x, y = face_up, z = trailing.z),
            blade_tint,
        )
        rl.draw_triangle_3d(
            rl.Vector3(x = hub.x, y = face_down, z = hub.z),
            rl.Vector3(x = trailing.x, y = face_down, z = trailing.z),
            rl.Vector3(x = leading.x, y = face_down, z = leading.z),
            blade_tint,
        )
        rl.draw_cylinder_ex(
            rl.Vector3(x = hub.x, y = hub.y + 0.006, z = hub.z),
            rl.Vector3(x = leading.x, y = hub.y + 0.006, z = leading.z),
            0.035,
            0.015,
            4,
            blade_color,
        )
        blade += 1


## A vertical (tower-style) fan with its axis along x, so the frame is parallel
## to the CPU's east face.  The frame is open and the disc is wireframe, so the
## core heat map stays readable.
function draw_fan_vertical(
    palette: theme.Theme,
    center: rl.Vector3,
    radius: float,
    phase: double,
    color: rl.Color,
) -> void:
    let frame = theme.dimmed(palette.border, 190)
    let edge = theme.dimmed(color, 130)
    let span = radius * 2.0 + 0.16
    ## A wireframe square in the y-z plane: no overlapping solid rails.
    rl.draw_cube_wires(
        rl.Vector3(x = center.x, y = center.y, z = center.z),
        0.10,
        span,
        span,
        frame,
    )
    rl.draw_cylinder_wires_ex(
        rl.Vector3(x = center.x - 0.04, y = center.y, z = center.z),
        rl.Vector3(x = center.x + 0.04, y = center.y, z = center.z),
        radius,
        radius,
        24,
        edge,
    )
    let hub = rl.Vector3(x = center.x, y = center.y, z = center.z)
    rl.draw_cylinder_ex(
        rl.Vector3(x = center.x - 0.06, y = center.y, z = center.z),
        rl.Vector3(x = center.x + 0.06, y = center.y, z = center.z),
        radius * 0.16,
        radius * 0.16,
        12,
        theme.mix(palette.muted, color, 0.35),
    )
    rl.draw_sphere(hub, radius * 0.10, theme.mix(color, palette.text, 0.18))
    let blade_color = theme.mix(palette.muted, color, 0.28)
    var blade: int = 0
    while blade < 7:
        let angle = phase + double<-blade * (6.283185307 / 7.0)
        let next = angle + 0.62
        let leading = rl.Vector3(
            x = center.x,
            y = center.y + float<-(math.cos(angle) * double<-radius * 0.92),
            z = center.z + float<-(math.sin(angle) * double<-radius * 0.92),
        )
        let trailing = rl.Vector3(
            x = center.x,
            y = center.y + float<-(math.cos(next) * double<-radius * 0.92),
            z = center.z + float<-(math.sin(next) * double<-radius * 0.92),
        )
        ## Two faces with a small x offset avoid coplanar depth fighting.
        let front = center.x + 0.003
        let back = center.x - 0.003
        let blade_tint = theme.dimmed(blade_color, 155)
        rl.draw_triangle_3d(
            rl.Vector3(x = front, y = hub.y, z = hub.z),
            rl.Vector3(x = front, y = leading.y, z = leading.z),
            rl.Vector3(x = front, y = trailing.y, z = trailing.z),
            blade_tint,
        )
        rl.draw_triangle_3d(
            rl.Vector3(x = back, y = hub.y, z = hub.z),
            rl.Vector3(x = back, y = trailing.y, z = trailing.z),
            rl.Vector3(x = back, y = leading.y, z = leading.z),
            blade_tint,
        )
        ## The spar sits just off the blade plane.
        rl.draw_cylinder_ex(
            rl.Vector3(x = center.x + 0.006, y = hub.y, z = hub.z),
            rl.Vector3(x = center.x + 0.006, y = leading.y, z = leading.z),
            0.035,
            0.015,
            4,
            blade_color,
        )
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
    let path = net_packet_path()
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


## The visible LAN -> NIC -> PCH link.  It stops at the chipset; packets then
## continue to the CPU on the shared DMI bus.
public function net_path() -> array[rl.Vector3, 3]:
    let y = TRACE_Y
    return array[rl.Vector3, 3](
        rl.Vector3(x = 8.6, y = y, z = -7.34),
        rl.Vector3(x = 8.6, y = y, z = -5.4),
        rl.Vector3(x = 8.6, y = y, z = 1.8),
    )


## The packet path follows the visible link, crosses the PCH, and then uses the
## CPU/PCH channel.
public function net_packet_path() -> array[rl.Vector3, 7]:
    let y = TRACE_Y
    return array[rl.Vector3, 7](
        rl.Vector3(x = 8.6, y = y, z = -7.34),
        rl.Vector3(x = 8.6, y = y, z = -5.4),
        rl.Vector3(x = 8.6, y = y, z = 1.8),
        rl.Vector3(x = 8.6, y = y, z = 3.05),
        rl.Vector3(x = 6.8, y = y, z = 3.05),
        rl.Vector3(x = -2.6, y = y, z = 3.05),
        rl.Vector3(x = -2.6, y = y, z = 1.9),
    )


## M.2 -> PCH -> CPU, following the storage trace and the shared DMI bus.
public function disk_path() -> array[rl.Vector3, 8]:
    let y = TRACE_Y
    return array[rl.Vector3, 8](
        rl.Vector3(x = 2.45, y = y, z = -4.95),
        rl.Vector3(x = 2.8, y = y, z = -4.95),
        rl.Vector3(x = 2.8, y = y, z = -4.05),
        rl.Vector3(x = 8.0, y = y, z = -4.05),
        rl.Vector3(x = 8.0, y = y, z = 3.05),
        rl.Vector3(x = 6.8, y = y, z = 3.05),
        rl.Vector3(x = -2.6, y = y, z = 3.05),
        rl.Vector3(x = -2.6, y = y, z = 1.9),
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
            rl.Vector3(x = -3.5, y = 2.15, z = GPU_Z),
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
        "SATA",
        rl.Vector3(x = 9.55, y = 2.05, z = 4.85),
        palette.disk_accent,
    )
    label(
        camera,
        bounds,
        "USB",
        rl.Vector3(x = 0.0, y = 1.35, z = 7.15),
        palette.net_accent,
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


## One-line storage summary for the hover panel: count, used/total, percent.
function format_drive_summary[N](
    sink: ref[str_buffer[N]],
    disks: ref[disk.DiskState],
    kind: disk.DriveKind,
) -> void:
    var count: int = 0
    var total: ulong = 0
    var used: ulong = 0
    var index: ptr_uint = 0
    while index < disks.drives.len():
        match disks.drives.at(index):
            Option.some as payload:
                if payload.value.kind == kind:
                    count += 1
                    total += payload.value.total
                    used += payload.value.used
            Option.none:
                pass
        index += 1
    if count == 0:
        sink.assign("empty slots")
        return
    var used_buffer: str_buffer[24]
    var total_buffer: str_buffer[24]
    format.format_bytes(ref_of(used_buffer), used)
    format.format_bytes(ref_of(total_buffer), total)
    var percent = 0.0
    if total > 0:
        percent = float<-used * 100.0 / float<-total
    sink.assign_format(f"#{count} drive")
    if count != 1:
        sink.append_format("s")
    sink.append_format(
        f" · #{used_buffer.as_str()}/#{total_buffer.as_str()}"
    )
    sink.append_format(f" · #{percent:.0}%")


function draw_tooltip(
    palette: theme.Theme,
    bounds: rl.Rectangle,
    index: int,
    snapshot: ref[sample.Snapshot],
) -> void:
    let mouse = rl.get_mouse_position()
    var panel_height: float = 58.0
    if index == 2 and snapshot.gpu.valid:
        panel_height = 74.0
    else if index == 1 and snapshot.memory.inventory.known:
        panel_height = 74.0
    var panel = layout.rect(mouse.x + 18.0, mouse.y + 18.0, 300.0, panel_height)
    if panel.x + panel.width > bounds.x + bounds.width - 12.0:
        panel.x = mouse.x - panel.width - 18.0
    if panel.y + panel.height > bounds.y + bounds.height - 12.0:
        panel.y = mouse.y - panel.height - 18.0
    rl.draw_rectangle_rounded(panel, 0.08, 10, theme.dimmed(palette.panel, 238))
    rl.draw_rectangle_rounded_lines_ex(
        panel, 0.08, 10, 1.0, palette.accent
    )
    var title = "? "
    ## Keep the formatted text in function-scope buffers: a `str` view into an
    ## arm-local `str_buffer` would be stale by the time the tooltip is drawn.
    var detail_buffer: str_buffer[160]
    var detail2_buffer: str_buffer[160]
    detail_buffer.assign("")
    detail2_buffer.assign("")
    match index:
        0:
            title = "CPU"
            var percent: str_buffer[24]
            format.format_percent(ref_of(percent), snapshot.cpu.total_percent, 1)
            var temperature: str_buffer[24]
            format.format_temperature(ref_of(temperature), snapshot.cpu.temp_c)
            detail_buffer.assign_format(
                f"#{snapshot.cpu.core_count} cores"
            )
            detail_buffer.append_format(
                f" · #{percent.as_str()} · #{temperature.as_str()}"
            )
        1:
            title = "DDR4"
            var used: str_buffer[24]
            var total: str_buffer[24]
            format.format_bytes(ref_of(used), snapshot.memory.used)
            format.format_bytes(ref_of(total), snapshot.memory.total)
            detail_buffer.assign_format(
                f"#{snapshot.memory.used_percent:.0}%"
            )
            detail_buffer.append_format(
                f" · #{used.as_str()} / #{total.as_str()}"
            )
            if snapshot.memory.inventory.known:
                let inventory = snapshot.memory.inventory
                let populated = inventory.populated_count()
                detail2_buffer.assign_format(
                    f"#{inventory.slots} slots · #{populated} populated"
                )
                var kind: str = ""
                var speed: int = 0
                var module_size: ulong = 0
                var uniform = true
                var dimm_index: ptr_uint = 0
                while dimm_index < inventory.dimms.len():
                    match inventory.dimms.at(dimm_index):
                        Option.some as payload:
                            if payload.value.size > 0:
                                if module_size == 0:
                                    module_size = payload.value.size
                                else if payload.value.size != module_size:
                                    uniform = false
                                if kind.len == 0:
                                    kind = payload.value.kind.as_str()
                                    speed = payload.value.speed_mts
                        Option.none:
                            pass
                    dimm_index += 1
                if uniform and module_size > 0:
                    var module_buffer: str_buffer[24]
                    format.format_bytes(
                        ref_of(module_buffer), module_size
                    )
                    detail2_buffer.append_format(
                        f" · #{populated} × #{module_buffer.as_str()}"
                    )
                if kind.len > 0:
                    detail2_buffer.append_format(f" · #{kind}")
                    if speed > 0:
                        detail2_buffer.append_format(f"-#{speed}")
        2:
            title = "GPU"
            if snapshot.gpu.valid:
                if snapshot.gpu.name.len() > 0:
                    title = snapshot.gpu.name.as_str()
                var temperature: str_buffer[24]
                format.format_temperature(ref_of(temperature), snapshot.gpu.temp_c)
                detail_buffer.assign_format(
                    f"SM #{snapshot.gpu.utilization:.0}%"
                )
                if snapshot.gpu.mem_utilization >= 0.0:
                    detail_buffer.append_format(
                        f" · VRAM #{snapshot.gpu.mem_utilization:.0}%"
                    )
                detail_buffer.append_format(f" · #{temperature.as_str()}")
                if snapshot.gpu.sm_clock_mhz > 0:
                    detail_buffer.append_format(
                        f" · #{snapshot.gpu.sm_clock_mhz} MHz"
                    )

                var has_value = false
                if snapshot.gpu.power_w >= 0.0:
                    if snapshot.gpu.power_limit_w > 0.0:
                        detail2_buffer.assign_format(
                            f"#{snapshot.gpu.power_w:.0}/"
                        )
                        detail2_buffer.append_format(
                            f"#{snapshot.gpu.power_limit_w:.0} W"
                        )
                    else:
                        detail2_buffer.assign_format(
                            f"#{snapshot.gpu.power_w:.0} W"
                        )
                    has_value = true
                if snapshot.gpu.fan_percent >= 0.0:
                    if has_value:
                        detail2_buffer.append_format(" · ")
                    detail2_buffer.append_format(
                        f"fan #{snapshot.gpu.fan_percent:.0}%"
                    )
                    has_value = true
                if snapshot.gpu.encoder >= 0.0:
                    if has_value:
                        detail2_buffer.append_format(" · ")
                    detail2_buffer.append_format(
                        f"enc #{snapshot.gpu.encoder:.0}%"
                    )
                    has_value = true
                if snapshot.gpu.decoder >= 0.0:
                    if has_value:
                        detail2_buffer.append_format(" · ")
                    detail2_buffer.append_format(
                        f"dec #{snapshot.gpu.decoder:.0}%"
                    )
                if detail2_buffer.len() == 0:
                    detail2_buffer.assign(
                        "aggregate SM activity, schematic layout"
                    )
            else:
                detail_buffer.assign("PCIe x16 slot")
        3:
            title = "CHIPSET"
            detail_buffer.assign_format(
                f"R #{snapshot.disks.read_rate:.0} B/s · W #{snapshot.disks.write_rate:.0} B/s"
            )
        4:
            title = "M.2 NVMe"
            format_drive_summary(
                ref_of(detail_buffer),
                ref_of(snapshot.disks),
                disk.DriveKind.nvme,
            )
        5:
            title = "LAN"
            match snapshot.network.selected_interface():
                Option.some as payload:
                    detail_buffer.assign_format(
                        f"#{payload.value.name.as_str()}"
                    )
                    detail_buffer.append_format(
                        f" · ↓#{payload.value.rx_rate:.0}"
                    )
                    detail_buffer.append_format(
                        f" · ↑#{payload.value.tx_rate:.0}"
                    )
                Option.none:
                    detail_buffer.assign("no active interface")
        6:
            title = "SATA"
            format_drive_summary(
                ref_of(detail_buffer),
                ref_of(snapshot.disks),
                disk.DriveKind.sata,
            )
        _:
            title = "USB"
            format_drive_summary(
                ref_of(detail_buffer),
                ref_of(snapshot.disks),
                disk.DriveKind.usb,
            )
    if index == 2 and snapshot.gpu.valid:
        draw.text_fitted(
            font.TextSize.sm,
            title,
            panel.x + 12.0,
            panel.y + 9.0,
            panel.width - 24.0,
            palette.accent,
        )
    else:
        font.draw(
            font.TextSize.sm,
            title,
            panel.x + 12.0,
            panel.y + 9.0,
            palette.accent,
        )
    draw.text_fitted(
        font.TextSize.xs,
        detail_buffer.as_str(),
        panel.x + 12.0,
        panel.y + 31.0,
        panel.width - 24.0,
        palette.muted,
    )
    if detail2_buffer.len() > 0:
        draw.text_fitted(
            font.TextSize.xs,
            detail2_buffer.as_str(),
            panel.x + 12.0,
            panel.y + 45.0,
            panel.width - 24.0,
            palette.dim,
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
    while index < 8:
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
        5: rl.BoundingBox(
            min = rl.Vector3(x = 7.4, y = 0.45, z = -8.0),
            max = rl.Vector3(x = 10.7, y = 1.8, z = -5.8),
        )
        6: rl.BoundingBox(
            min = rl.Vector3(x = 9.2, y = 0.45, z = 4.2),
            max = rl.Vector3(x = 10.3, y = 1.45, z = 6.7),
        )
        _: rl.BoundingBox(
            min = rl.Vector3(x = -2.3, y = 0.45, z = 6.55),
            max = rl.Vector3(x = 2.3, y = 1.0, z = 7.5),
        )


function trace(points: span[rl.Vector3], color: rl.Color) -> void:
    var index: ptr_uint = 0
    while index + 1 < points.len:
        rl.draw_cylinder_ex(
            unsafe: read(points.data + index),
            unsafe: read(points.data + index + 1),
            TRACE_RADIUS,
            TRACE_RADIUS,
            5,
            color,
        )
        index += 1
    ## Round the elbows so a right-angle route reads as one continuous trace.
    index = 1
    while index + 1 < points.len:
        rl.draw_sphere(unsafe: read(points.data + index), TRACE_RADIUS, color)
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

## Pure math behind the 3D mainboard pulses and camera framing.

import std.raylib as rl
import ui.board as board


@[test]
function test_rate_level() -> void:
    expect_eq(board.rate_level(0.0), 0.0)
    expect(board.rate_level(1024.0) > 0.2)
    expect(board.rate_level(1024.0 * 1024.0) > 0.6)
    expect(board.rate_level(100.0 * 1024.0 * 1024.0) > 0.95)
    expect(board.rate_level(1.0e18) <= 1.0)


@[test]
function test_point_on_path() -> void:
    let path: array[rl.Vector3, 3] = (
        rl.Vector3(x = 0.0, y = 0.0, z = 0.0),
        rl.Vector3(x = 2.0, y = 0.0, z = 0.0),
        rl.Vector3(x = 2.0, y = 0.0, z = 2.0),
    )
    let start = board.point_on_path(path.as_span(), 0.0)
    expect_eq(start.x, 0.0)
    expect_eq(start.z, 0.0)
    let corner = board.point_on_path(path.as_span(), 0.5)
    expect_eq(corner.x, 2.0)
    expect_eq(corner.z, 0.0)
    let middle = board.point_on_path(path.as_span(), 0.75)
    expect_eq(middle.x, 2.0)
    expect_eq(middle.z, 1.0)
    let finish = board.point_on_path(path.as_span(), 1.0)
    expect_eq(finish.x, 2.0)
    expect_eq(finish.z, 2.0)

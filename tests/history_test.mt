## Fixed history ordering and wrap behaviour.

import history


@[test]
function test_growth() -> void:
    var values = history.History.create()
    values.push(1.0)
    values.push(2.0)
    values.push(3.0)
    expect_eq(values.len(), 3)
    expect_eq(values.at(0), 1.0)
    expect_eq(values.at(2), 3.0)
    expect_eq(values.last(), 3.0)
    expect_eq(values.peak(0.0), 3.0)
    expect_eq(values.average(), 2.0)


@[test]
function test_wrap() -> void:
    var values = history.History.create()
    var index: int = 0
    while index < 1030:
        values.push(float<-index)
        index += 1
    expect_eq(values.len(), history.CAPACITY)
    expect_eq(values.at(0), 6.0)
    expect_eq(values.last(), 1029.0)
    expect_eq(values.peak(0.0), 1029.0)


@[test]
function test_window() -> void:
    var values = history.History.create()
    values.push(1.0)
    values.push(2.0)
    values.push(3.0)
    values.push(4.0)
    var window_values = zero[array[float, history.CAPACITY]]
    values.window(ref_of(window_values), 3)
    expect_eq(window_values[0], 2.0)
    expect_eq(window_values[1], 3.0)
    expect_eq(window_values[2], 4.0)


@[test]
function test_empty() -> void:
    let values = history.History.create()
    expect_eq(values.len(), 0)
    expect_eq(values.at(0), 0.0)
    expect_eq(values.last(), 0.0)
    expect_eq(values.peak(1.5), 1.5)
    expect_eq(values.average(), 0.0)

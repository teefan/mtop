## Human formatting, checked without a window.

import format
import std.string as string

@[test]
function test_bytes() -> void:
    var buffer: str_buffer[64]
    format.format_bytes(ref_of(buffer), 512)
    expect_eq(buffer.as_str(), "512 B")
    format.format_bytes(ref_of(buffer), 1024)
    expect_eq(buffer.as_str(), "1.00 KiB")
    format.format_bytes(ref_of(buffer), 1536)
    expect_eq(buffer.as_str(), "1.50 KiB")
    format.format_bytes(ref_of(buffer), 10 * 1024 * 1024)
    expect_eq(buffer.as_str(), "10.0 MiB")
    format.format_bytes(ref_of(buffer), 200 * 1024 * 1024)
    expect_eq(buffer.as_str(), "200 MiB")
    var three_gib: ulong = 3
    three_gib = three_gib * 1024 * 1024 * 1024
    format.format_bytes(ref_of(buffer), three_gib)
    expect_eq(buffer.as_str(), "3.00 GiB")

@[test]
function test_rates() -> void:
    var buffer: str_buffer[64]
    format.format_rate(ref_of(buffer), 512.0)
    expect_eq(buffer.as_str(), "512 B/s")
    format.format_rate(ref_of(buffer), 2048.0)
    expect_eq(buffer.as_str(), "2.0 KiB/s")
    format.format_rate(ref_of(buffer), 5.0 * 1024.0 * 1024.0)
    expect_eq(buffer.as_str(), "5.0 MiB/s")

@[test]
function test_duration() -> void:
    var buffer: str_buffer[64]
    format.format_duration(ref_of(buffer), 42)
    expect_eq(buffer.as_str(), "42s")
    format.format_duration(ref_of(buffer), 125)
    expect_eq(buffer.as_str(), "2m 05s")
    format.format_duration(ref_of(buffer), 3661)
    expect_eq(buffer.as_str(), "1h 01m")
    format.format_duration(ref_of(buffer), 90061)
    expect_eq(buffer.as_str(), "1d 1h")

@[test]
function test_percent_temperature_frequency() -> void:
    var buffer: str_buffer[64]
    format.format_percent(ref_of(buffer), 42.34, 1)
    expect_eq(buffer.as_str(), "42.3%")
    format.format_percent(ref_of(buffer), -1.0, 1)
    expect_eq(buffer.as_str(), "--")
    format.format_temperature(ref_of(buffer), 62.4)
    expect_eq(buffer.as_str(), "62°C")
    format.format_temperature(ref_of(buffer), -1000.0)
    expect_eq(buffer.as_str(), "--")
    format.format_frequency(ref_of(buffer), 3600.0)
    expect_eq(buffer.as_str(), "3.60 GHz")
    format.format_frequency(ref_of(buffer), 800.0)
    expect_eq(buffer.as_str(), "800 MHz")

@[test]
function test_count() -> void:
    var buffer: str_buffer[32]
    format.format_count(ref_of(buffer), 12345)
    expect_eq(buffer.as_str(), "12345")

## Human-readable units for the UI.
##
## Formatting writes into a caller-owned `str_buffer`, so a 60 fps frame does
## not allocate for every label.  The tests use the same functions and compare
## `as_str()`.

## 1024-based sizes with one decimal below 100, no decimal above.
public function format_bytes[N](sink: ref[str_buffer[N]], value: ulong) -> void:
    sink.clear()
    var amount: double = double<-value
    if value < 1024:
        sink.assign_format(f"#{value} B")
        return
    amount /= 1024.0
    if amount < 1024.0:
        if amount < 10.0:
            sink.assign_format(f"#{amount:.2} KiB")
        else if amount < 100.0:
            sink.assign_format(f"#{amount:.1} KiB")
        else:
            sink.assign_format(f"#{amount:.0} KiB")
        return
    amount /= 1024.0
    if amount < 1024.0:
        if amount < 10.0:
            sink.assign_format(f"#{amount:.2} MiB")
        else if amount < 100.0:
            sink.assign_format(f"#{amount:.1} MiB")
        else:
            sink.assign_format(f"#{amount:.0} MiB")
        return
    amount /= 1024.0
    if amount < 1024.0:
        if amount < 10.0:
            sink.assign_format(f"#{amount:.2} GiB")
        else if amount < 100.0:
            sink.assign_format(f"#{amount:.1} GiB")
        else:
            sink.assign_format(f"#{amount:.0} GiB")
        return
    amount /= 1024.0
    if amount < 1024.0:
        sink.assign_format(f"#{amount:.1} TiB")
        return
    amount /= 1024.0
    sink.assign_format(f"#{amount:.1} PiB")


## Network and disk rates.  `value` is bytes per second.
public function format_rate[N](sink: ref[str_buffer[N]], value: double) -> void:
    sink.clear()
    if value < 1024.0:
        sink.assign_format(f"#{value:.0} B/s")
    else if value < 1024.0 * 1024.0:
        sink.assign_format(f"#{(value / 1024.0):.1} KiB/s")
    else if value < 1024.0 * 1024.0 * 1024.0:
        sink.assign_format(f"#{(value / (1024.0 * 1024.0)):.1} MiB/s")
    else:
        sink.assign_format(f"#{(value / (1024.0 * 1024.0 * 1024.0)):.2} GiB/s")


## Total bytes transferred this session.
public function format_transfer[N](sink: ref[str_buffer[N]], value: ulong) -> void:
    format_bytes(sink, value)


## `3d 14h`, `2h 09m`, `14m 03s`, `42s`.  Padding is manual because format
## strings support precision and integer bases, not zero-padded widths.
public function format_duration[N](sink: ref[str_buffer[N]], seconds: ulong) -> void:
    sink.clear()
    let days = seconds / 86400
    let hours = seconds % 86400 / 3600
    let minutes = seconds % 3600 / 60
    let secs = seconds % 60
    if days > 0:
        sink.assign_format(f"#{days}d #{hours}h")
    else if hours > 0:
        sink.assign_format(f"#{hours}h ")
        if minutes < 10:
            sink.append("0")
        sink.append_format(f"#{minutes}m")
    else if minutes > 0:
        sink.assign_format(f"#{minutes}m ")
        if secs < 10:
            sink.append("0")
        sink.append_format(f"#{secs}s")
    else:
        sink.assign_format(f"#{secs}s")


## `62.4%`, `7%`, or `--` when the caller passes a negative value.
public function format_percent[N](
    sink: ref[str_buffer[N]],
    value: float,
    decimals: int,
) -> void:
    sink.clear()
    if value < 0.0:
        sink.assign("--")
    else if decimals <= 0:
        sink.assign_format(f"#{value:.0}%")
    else if decimals == 1:
        sink.assign_format(f"#{value:.1}%")
    else:
        sink.assign_format(f"#{value:.2}%")


## `42°C`, or `--` when the sensor is absent.
public function format_temperature[N](sink: ref[str_buffer[N]], celsius: float) -> void:
    sink.clear()
    if celsius < -100.0:
        sink.assign("--")
    else:
        sink.assign_format(f"#{celsius:.0}°C")


## `1.40 GHz`, `800 MHz`.
public function format_frequency[N](sink: ref[str_buffer[N]], megahertz: float) -> void:
    sink.clear()
    if megahertz <= 0.0:
        sink.assign("--")
    else if megahertz >= 1000.0:
        sink.assign_format(f"#{(megahertz / 1000.0):.2} GHz")
    else:
        sink.assign_format(f"#{megahertz:.0} MHz")


## Compact unsigned number for PID-like counters.
public function format_count[N](sink: ref[str_buffer[N]], value: ulong) -> void:
    sink.clear()
    sink.assign_format(f"#{value}")

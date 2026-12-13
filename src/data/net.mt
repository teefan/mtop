## Network interfaces, rates, and session totals from `/proc/net/dev`.
##
## Rates are deltas, so the caller passes the elapsed seconds since the last
## refresh.  A new interface starts at zero rather than reporting the whole
## kernel counter as one second of traffic.

import data.io as io
import data.parse as parse
import history
import std.process as process
import std.string as string
import std.vec as vec

public struct NetIface:
    name: string.String
    ipv4: string.String
    connected: bool
    rx_bytes: ulong
    tx_bytes: ulong
    rx_packets: ulong
    tx_packets: ulong
    rx_errors: ulong
    tx_errors: ulong
    rx_dropped: ulong
    tx_dropped: ulong
    previous_rx: ulong
    previous_tx: ulong
    rx_rate: double
    tx_rate: double
    rx_pps: double
    tx_pps: double
    rx_error_delta: ulong
    tx_error_delta: ulong
    rx_drop_delta: ulong
    tx_drop_delta: ulong
    rx_session: ulong
    tx_session: ulong
    link_speed_mbps: int
    seen: bool


struct InterfaceSample:
    rx_bytes: ulong
    tx_bytes: ulong
    rx_packets: ulong
    tx_packets: ulong
    rx_errors: ulong
    tx_errors: ulong
    rx_dropped: ulong
    tx_dropped: ulong

public struct NetState:
    interfaces: vec.Vec[NetIface]
    selected: ptr_uint
    down_history: history.History
    up_history: history.History
    addresses_loaded: bool


extending NetState:
    public static function create() -> NetState:
        return NetState(
            interfaces = vec.Vec[NetIface].create(),
            selected = 0,
            down_history = history.History.create(),
            up_history = history.History.create(),
            addresses_loaded = false,
        )

    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            match this.interfaces.at(index):
                Option.some as payload:
                    var iface = payload.value
                    iface.name.release()
                    iface.ipv4.release()
                Option.none:
                    pass
            index += 1
        this.interfaces.release()

    public editable function refresh(dt: double) -> void:
        let elapsed = if dt > 0.01: dt else: 1.0
        if not this.addresses_loaded:
            this.load_addresses()

        match io.read_text("/proc/net/dev"):
            Option.none:
                return
            Option.some as payload:
                var page = payload.value
                defer: page.release()
                this.consume(page.as_str(), elapsed)
                this.choose_interface()
                this.push_history()

    public editable function consume(text: str, elapsed: double) -> void:
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            let pointer = this.interfaces.get(index) else:
                index += 1
                continue
            unsafe:
                read(pointer).seen = false
            index += 1

        var lines = parse.Lines.create(text)
        let _ = lines.next()
        let _ = lines.next()
        while true:
            match lines.next():
                Option.none:
                    break
                Option.some as payload:
                    let line = payload.value
                    match parse.find(line, ":"):
                        Option.none:
                            pass
                        Option.some as colon:
                            let raw_name = line[0..colon.value].trim_ascii_whitespace()
                            if raw_name.len == 0:
                                continue
                            let rates = line[colon.value + 1..line.len]
                            var rate_words = parse.Words.create(rates)
                            var field: int = 0
                            var rx: ulong = 0
                            var tx: ulong = 0
                            var rx_packets: ulong = 0
                            var tx_packets: ulong = 0
                            var rx_errors: ulong = 0
                            var tx_errors: ulong = 0
                            var rx_dropped: ulong = 0
                            var tx_dropped: ulong = 0
                            while field < 16:
                                match rate_words.next():
                                    Option.some as token:
                                        if field == 0:
                                            rx = parse.parse_ulong(token.value)
                                        else if field == 1:
                                            rx_packets = parse.parse_ulong(token.value)
                                        else if field == 2:
                                            rx_errors = parse.parse_ulong(token.value)
                                        else if field == 3:
                                            rx_dropped = parse.parse_ulong(token.value)
                                        else if field == 8:
                                            tx = parse.parse_ulong(token.value)
                                        else if field == 9:
                                            tx_packets = parse.parse_ulong(token.value)
                                        else if field == 10:
                                            tx_errors = parse.parse_ulong(token.value)
                                        else if field == 11:
                                            tx_dropped = parse.parse_ulong(token.value)
                                    Option.none:
                                        break
                                field += 1
                            this.update_interface(
                                raw_name,
                                InterfaceSample(
                                    rx_bytes = rx,
                                    tx_bytes = tx,
                                    rx_packets = rx_packets,
                                    tx_packets = tx_packets,
                                    rx_errors = rx_errors,
                                    tx_errors = tx_errors,
                                    rx_dropped = rx_dropped,
                                    tx_dropped = tx_dropped,
                                ),
                                elapsed,
                            )

        this.remove_missing()

    editable function update_interface(
        name: str,
        sample: InterfaceSample,
        elapsed: double,
    ) -> void:
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            match this.interfaces.at(index):
                Option.some as payload:
                    var updated = payload.value
                    if updated.name.as_str().equal(name):
                        if updated.seen:
                            return
                        updated.seen = true
                        let rx_delta = counter_delta(
                            sample.rx_bytes, updated.previous_rx
                        )
                        let tx_delta = counter_delta(
                            sample.tx_bytes, updated.previous_tx
                        )
                        let rx_packet_delta = counter_delta(
                            sample.rx_packets, updated.rx_packets
                        )
                        let tx_packet_delta = counter_delta(
                            sample.tx_packets, updated.tx_packets
                        )
                        updated.rx_rate = double<-rx_delta / elapsed
                        updated.tx_rate = double<-tx_delta / elapsed
                        updated.rx_pps = double<-rx_packet_delta / elapsed
                        updated.tx_pps = double<-tx_packet_delta / elapsed
                        updated.rx_session += rx_delta
                        updated.tx_session += tx_delta
                        updated.rx_error_delta = counter_delta(
                            sample.rx_errors, updated.rx_errors
                        )
                        updated.tx_error_delta = counter_delta(
                            sample.tx_errors, updated.tx_errors
                        )
                        updated.rx_drop_delta = counter_delta(
                            sample.rx_dropped, updated.rx_dropped
                        )
                        updated.tx_drop_delta = counter_delta(
                            sample.tx_dropped, updated.tx_dropped
                        )
                        updated.previous_rx = sample.rx_bytes
                        updated.previous_tx = sample.tx_bytes
                        updated.rx_bytes = sample.rx_bytes
                        updated.tx_bytes = sample.tx_bytes
                        updated.rx_packets = sample.rx_packets
                        updated.tx_packets = sample.tx_packets
                        updated.rx_errors = sample.rx_errors
                        updated.tx_errors = sample.tx_errors
                        updated.rx_dropped = sample.rx_dropped
                        updated.tx_dropped = sample.tx_dropped
                        updated.connected = read_operstate(name)
                        updated.link_speed_mbps = read_link_speed(name)
                        let pointer = this.interfaces.get(index) else:
                            return
                        unsafe:
                            read(pointer) = updated
                        return
                Option.none:
                    pass
            index += 1

        let fresh = NetIface(
            name = string.String.from_str(name),
            ipv4 = string.String.create(),
            connected = read_operstate(name),
            rx_bytes = sample.rx_bytes,
            tx_bytes = sample.tx_bytes,
            rx_packets = sample.rx_packets,
            tx_packets = sample.tx_packets,
            rx_errors = sample.rx_errors,
            tx_errors = sample.tx_errors,
            rx_dropped = sample.rx_dropped,
            tx_dropped = sample.tx_dropped,
            previous_rx = sample.rx_bytes,
            previous_tx = sample.tx_bytes,
            rx_rate = 0.0,
            tx_rate = 0.0,
            rx_pps = 0.0,
            tx_pps = 0.0,
            rx_error_delta = 0,
            tx_error_delta = 0,
            rx_drop_delta = 0,
            tx_drop_delta = 0,
            rx_session = 0,
            tx_session = 0,
            link_speed_mbps = read_link_speed(name),
            seen = true,
        )
        this.interfaces.push(fresh)

    editable function remove_missing() -> void:
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            var remove = false
            match this.interfaces.at(index):
                Option.some as payload:
                    remove = not payload.value.seen
                Option.none:
                    pass
            if remove:
                match this.interfaces.swap_remove(index):
                    Option.some as payload:
                        var dead = payload.value
                        dead.name.release()
                        dead.ipv4.release()
                    Option.none:
                        pass
            else:
                index += 1
        if this.selected >= this.interfaces.len() and this.interfaces.len() > 0:
            this.selected = 0

    ## Default to the busiest non-loopback interface, keeping an explicit
    ## selection stable unless it disappears.
    editable function choose_interface() -> void:
        if this.interfaces.len() == 0:
            this.selected = 0
            return
        if this.selected < this.interfaces.len():
            match this.interfaces.at(this.selected):
                Option.some as payload:
                    let current = payload.value
                    if current.connected and not current.name.as_str().equal("lo"):
                        return
                Option.none:
                    pass
        var best: ptr_uint = 0
        var best_score: double = -1.0
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            match this.interfaces.at(index):
                Option.some as payload:
                    let iface = payload.value
                    let is_loop = iface.name.as_str().equal("lo")
                    var score = iface.rx_rate + iface.tx_rate
                    if is_loop:
                        score = -1.0
                    if iface.connected:
                        score += 1.0
                    if score > best_score:
                        best_score = score
                        best = index
                Option.none:
                    pass
            index += 1
        this.selected = best

    editable function push_history() -> void:
        if this.interfaces.len() == 0:
            this.down_history.push(0.0)
            this.up_history.push(0.0)
            return
        match this.interfaces.at(this.selected):
            Option.some as payload:
                let iface = payload.value
                this.down_history.push(float<-iface.rx_rate)
                this.up_history.push(float<-iface.tx_rate)
            Option.none:
                this.down_history.push(0.0)
                this.up_history.push(0.0)

    public editable function next_interface() -> void:
        if this.interfaces.len() == 0:
            return
        this.selected += 1
        if this.selected >= this.interfaces.len():
            this.selected = 0
        this.down_history.clear()
        this.up_history.clear()

    public function selected_interface() -> Option[NetIface]:
        return this.interfaces.at(this.selected)

    ## One `ip` call at startup is cheaper and more portable than binding
    ## getifaddrs + sockaddr unions for a label.
    editable function load_addresses() -> void:
        this.addresses_loaded = true
        let args: array[str, 6] = ("ip", "-o", "-4", "addr", "show", "up")
        match process.capture(args.as_span()):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return
            Result.success as payload:
                var result = payload.value
                defer:
                    result.stdout.release()
                    result.stderr.release()
                var lines = parse.Lines.create(result.stdout.as_str())
                while true:
                    match lines.next():
                        Option.none:
                            break
                        Option.some as line:
                            var words = parse.Words.create(line.value)
                            let _ = words.next()
                            match words.next():
                                Option.some as name:
                                    match words.next():
                                        Option.some as inet:
                                            if inet.value.equal("inet"):
                                                match words.next():
                                                    Option.some as address:
                                                        this.assign_address(
                                                            name.value,
                                                            address.value,
                                                        )
                                                    Option.none:
                                                        pass
                                        Option.none:
                                            pass
                                Option.none:
                                    pass

    editable function assign_address(name: str, cidr: str) -> void:
        var address = cidr
        match parse.find(cidr, "/"):
            Option.some as slash:
                address = cidr[0..slash.value]
            Option.none:
                pass
        var index: ptr_uint = 0
        while index < this.interfaces.len():
            match this.interfaces.at(index):
                Option.some as payload:
                    if payload.value.name.as_str().equal(name):
                        let pointer = this.interfaces.get(index) else:
                            return
                        unsafe:
                            read(pointer).ipv4.release()
                            read(pointer).ipv4 = string.String.from_str(address)
                        return
                Option.none:
                    pass
            index += 1


function read_operstate(name: str) -> bool:
    var base = string.String.create()
    defer: base.release()
    base.assign("/sys/class/net/")
    base.append(name)
    base.append("/operstate")
    match io.read_first_line(base.as_str()):
        Option.some as value:
            var state = value.value
            defer: state.release()
            return state.as_str().equal("up") or state.as_str().equal("unknown")
        Option.none:
            return false


## Negotiated link rate in Mb/s.  Wi-Fi, virtual interfaces, and some drivers
## return EINVAL or -1; `-1` means unknown and the UI hides it.
function read_link_speed(name: str) -> int:
    var base = string.String.create()
    defer: base.release()
    base.assign("/sys/class/net/")
    base.append(name)
    base.append("/speed")
    match io.read_first_line(base.as_str()):
        Option.some as value:
            var text = value.value
            defer: text.release()
            let speed = parse.parse_int(text.as_str())
            if speed > 0 and speed <= 1000000 and has_device(name):
                return speed
        Option.none:
            pass
    return -1


## A real NIC has a `device` link; a bridge, tunnel, or userspace WARP
## interface does not.  Some virtual drivers still report a fake speed, so the
## presence check matters more than the value.
function has_device(name: str) -> bool:
    var base = string.String.create()
    defer: base.release()
    base.assign("/sys/class/net/")
    base.append(name)
    base.append("/device/uevent")
    match io.read_first_line(base.as_str()):
        Option.some as value:
            var text = value.value
            text.release()
            return true
        Option.none:
            return false


function counter_delta(current: ulong, previous: ulong) -> ulong:
    if current < previous:
        return 0
    return current - previous

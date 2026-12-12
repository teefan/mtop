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
    previous_rx: ulong
    previous_tx: ulong
    rx_rate: double
    tx_rate: double
    rx_session: ulong
    tx_session: ulong
    seen: bool

public struct NetState:
    interfaces: vec.Vec[NetIface]
    selected: ptr_uint
    down_history: history.History
    up_history: history.History
    addresses_loaded: bool
    sample_count: ptr_uint


extending NetState:
    public static function create() -> NetState:
        return NetState(
            interfaces = vec.Vec[NetIface].create(),
            selected = 0,
            down_history = history.History.create(),
            up_history = history.History.create(),
            addresses_loaded = false,
            sample_count = 0,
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
                this.sample_count += 1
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
                            while field < 16:
                                match rate_words.next():
                                    Option.some as token:
                                        if field == 0:
                                            rx = parse.parse_ulong(token.value)
                                        else if field == 8:
                                            tx = parse.parse_ulong(token.value)
                                    Option.none:
                                        break
                                field += 1
                            this.update_interface(raw_name, rx, tx, elapsed)

        this.remove_missing()

    editable function update_interface(
        name: str,
        rx: ulong,
        tx: ulong,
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
                        if updated.previous_rx <= rx:
                            let delta_rx = rx - updated.previous_rx
                            updated.rx_rate = delta_rx / elapsed
                            updated.rx_session += delta_rx
                        else:
                            updated.rx_rate = 0.0
                        if updated.previous_tx <= tx:
                            let delta_tx = tx - updated.previous_tx
                            updated.tx_rate = delta_tx / elapsed
                            updated.tx_session += delta_tx
                        else:
                            updated.tx_rate = 0.0
                        updated.previous_rx = rx
                        updated.previous_tx = tx
                        updated.rx_bytes = rx
                        updated.tx_bytes = tx
                        updated.connected = read_operstate(name)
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
            rx_bytes = rx,
            tx_bytes = tx,
            previous_rx = rx,
            previous_tx = tx,
            rx_rate = 0.0,
            tx_rate = 0.0,
            rx_session = 0,
            tx_session = 0,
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

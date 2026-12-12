## Fixed-capacity float history.
##
## One sample per slot, newest at `count - 1`.  The capacity is a compile-time
## constant because every graph in the UI uses the same window and a Vec would
## shift (or reserve) on every sample.  1024 samples covers 17 minutes at the
## default 1 s interval and 4 minutes at 250 ms.

public const CAPACITY: ptr_uint = 1024

public struct History:
    values: array[float, CAPACITY]
    head: ptr_uint
    count: ptr_uint

extending History:
    public static function create() -> History:
        return History(
            values = zero[array[float, CAPACITY]],
            head = 0,
            count = 0,
        )

    public editable function clear() -> void:
        this.head = 0
        this.count = 0

    public editable function push(value: float) -> void:
        this.values[this.head] = value
        this.head += 1
        if this.head >= CAPACITY:
            this.head = 0
        if this.count < CAPACITY:
            this.count += 1

    public function len() -> ptr_uint:
        return this.count

    ## `0` is the oldest retained sample, `len() - 1` the newest.
    public function at(index: ptr_uint) -> float:
        if index >= this.count:
            return 0.0
        let oldest = if this.count == CAPACITY: this.head else: 0
        var slot = oldest + index
        if slot >= CAPACITY:
            slot -= CAPACITY
        return this.values[slot]

    public function last() -> float:
        if this.count == 0:
            return 0.0
        var slot = this.head
        if slot == 0:
            slot = CAPACITY - 1
        else:
            slot -= 1
        return this.values[slot]

    ## Largest value in the retained window.  `floor` keeps an idle graph from
    ## auto-scaling to a 0.4 % wobble.
    public function peak(floor: float) -> float:
        var result = floor
        var index: ptr_uint = 0
        while index < this.count:
            let value = this.at(index)
            if value > result:
                result = value
            index += 1
        return result

    ## Average of the retained window.
    public function average() -> float:
        if this.count == 0:
            return 0.0
        var total: double = 0.0
        var index: ptr_uint = 0
        while index < this.count:
            total += double<-this.at(index)
            index += 1
        return float<-(total / double<-this.count)

    ## Copy the newest `width` samples into `out` (oldest first) for a graph of
    ## exactly `width` columns.  Missing history on the right is the last value,
    ## so a fresh graph is a flat line rather than an empty box.
    public function window(sink: ref[array[float, CAPACITY]], width: ptr_uint) -> void:
        let available = this.count
        var column: ptr_uint = 0
        while column < width and column < CAPACITY:
            let source = if available >= width: available - width + column else: column
            let value = if source < available: this.at(source) else: this.last()
            read(sink)[column] = value
            column += 1

## View-only state: selection, scroll, filter, overlay, and the inspector cache.
##
## This module imports the data model but not the app, so both `app.mt` and the
## UI modules can share it without an import cycle.

import data.proc as procs
import data.sample as sample
import std.string as string
import sys
import std.vec as vec

public enum Overlay: int
    none = 0
    help = 1
    options = 2
    signal = 3

public struct State:
    selected_pid: int
    scroll: int
    filter_buffer: str_buffer[128]
    filter_editing: bool
    filter_focus: bool
    tree: bool
    paused: bool
    sort: procs.ProcSort
    reverse: bool
    show_details: bool
    rows: vec.Vec[procs.ProcRow]
    rows_dirty: bool
    details: procs.ProcDetails
    details_pid: int
    overlay: Overlay
    pending_signal: int
    pending_pid: int
    toast: string.String
    toast_until: double
    options_theme: string.String

extending State:
    public static function create() -> State:
        return State(
            selected_pid = 0,
            scroll = 0,
            filter_buffer = zero[str_buffer[128]],
            filter_editing = false,
            filter_focus = false,
            tree = false,
            paused = false,
            sort = procs.ProcSort.cpu,
            reverse = true,
            show_details = true,
            rows = vec.Vec[procs.ProcRow].create(),
            rows_dirty = true,
            details = procs.ProcDetails.empty(),
            details_pid = 0,
            overlay = Overlay.none,
            pending_signal = -1,
            pending_pid = 0,
            toast = string.String.create(),
            toast_until = 0.0,
            options_theme = string.String.create(),
        )

    public editable function release() -> void:
        this.rows.release()
        this.details.release()
        this.toast.release()
        this.options_theme.release()

    public function filter() -> str:
        return this.filter_buffer.as_str()

    public editable function clear_filter() -> void:
        this.filter_buffer.clear()
        this.rows_dirty = true

    public editable function set_filter(text_value: str) -> void:
        this.filter_buffer.assign(text_value)
        this.rows_dirty = true

    ## Sort and flatten the process vector.  The caller sets `rows_dirty` when
    ## sort/filter/tree changes.
    public editable function rebuild(snapshot: ref[sample.Snapshot]) -> void:
        procs.sort_processes(
            ref_of(snapshot.processes.processes), this.sort, this.reverse
        )
        this.rows.release()
        this.rows = procs.build_rows(
            ref_of(snapshot.processes.processes),
            this.tree,
            this.filter(),
        )
        this.rows_dirty = false
        this.sync_selection()

    public editable function sync_selection() -> void:
        if this.rows.len() == 0:
            this.selected_pid = 0
            this.scroll = 0
            return
        if this.row_index(this.selected_pid) >= 0:
            return
        match this.rows.at(0):
            Option.some as first:
                this.selected_pid = first.value.pid
            Option.none:
                this.selected_pid = 0
        this.scroll = 0

    public function row_index(pid: int) -> int:
        var index: ptr_uint = 0
        while index < this.rows.len():
            match this.rows.at(index):
                Option.some as row:
                    if row.value.pid == pid:
                        return int<-index
                Option.none:
                    pass
            index += 1
        return -1

    public function selected_index() -> int:
        return this.row_index(this.selected_pid)

    public editable function select_index(index: int, visible_rows: int) -> void:
        if this.rows.len() == 0:
            return
        var target = index
        if target < 0:
            target = 0
        if target >= int<-this.rows.len():
            target = int<-this.rows.len() - 1
        match this.rows.at(ptr_uint<-target):
            Option.some as row:
                this.selected_pid = row.value.pid
            Option.none:
                pass
        this.ensure_visible(visible_rows)

    public editable function move(delta: int, visible_rows: int) -> void:
        let current = this.selected_index()
        if current < 0:
            this.select_index(0, visible_rows)
            return
        this.select_index(current + delta, visible_rows)

    public editable function ensure_visible(visible_rows: int) -> void:
        let rows = if visible_rows > 1: visible_rows else: 1
        let current = this.selected_index()
        if current < 0:
            return
        if current < this.scroll:
            this.scroll = current
        else if current >= this.scroll + rows:
            this.scroll = current - rows + 1
        if this.scroll < 0:
            this.scroll = 0
        if this.scroll > int<-this.rows.len() - rows and int<-this.rows.len() > rows:
            this.scroll = int<-this.rows.len() - rows
        if this.scroll < 0:
            this.scroll = 0

    public editable function set_sort(key: procs.ProcSort) -> void:
        if this.sort == key:
            this.reverse = not this.reverse
        else:
            this.sort = key
            var numeric = false
            if key == procs.ProcSort.cpu:
                numeric = true
            if key == procs.ProcSort.memory:
                numeric = true
            if key == procs.ProcSort.threads:
                numeric = true
            this.reverse = numeric
        this.rows_dirty = true

    public editable function refresh_details(snapshot: ref[sample.Snapshot]) -> void:
        if not this.show_details or this.selected_pid <= 0:
            return
        match snapshot.processes.find(this.selected_pid):
            Option.none:
                if this.details_pid != 0:
                    this.details.release()
                    this.details = procs.ProcDetails.empty()
                    this.details_pid = 0
            Option.some as payload:
                this.details.release()
                this.details = procs.read_details(
                    payload.value,
                    snapshot.system.uptime_seconds,
                    sys.clock_ticks(),
                    snapshot.system.page_size,
                )
                this.details_pid = this.selected_pid

    public editable function toast_message(message: str, now: double) -> void:
        this.toast.release()
        this.toast.assign(message)
        this.toast_until = now + 3.5

    public function toast_active(now: double) -> bool:
        return now < this.toast_until and this.toast.len() > 0

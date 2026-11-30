#+build !freestanding
package log_history

import "core:testing"
import op "modus:contract/operation"
import "modus:contract/value_kinds"

// A history, a filter and a view of one test: the history is too large for
// the stack.
@(private = "file")
Bench :: struct {
	history: History,
	filter:  Filter,
	view:    View,
	take:    Take_State,
}

@(private = "file")
bench_make :: proc() -> ^Bench {
	bench := new(Bench)
	bench.take = {history = &bench.history, filter = &bench.filter, view = &bench.view}
	return bench
}

@(private = "file")
record_of :: proc(sequence: u64, process: u16, name: string, level: op.Log_Level = .Info) -> (record: op.Log_Record) {
	record.sequence = sequence
	record.time = sequence * 1000
	record.process = process
	record.process_serial = u32(process) + 100
	record.level = level
	copy(record.name[:], name)
	return
}

@(private = "file")
row_add :: proc(bench: ^Bench, sequence: u64, process: u16, name: string, text: string, level: op.Log_Level = .Info) -> bool {
	record := record_of(sequence, process, name, level)
	return history_add(&bench.history, {head = &record, level = level, form = .Text, record_count = 1, text = transmute([]u8)text}, &bench.filter, &bench.view)
}

// The counts of the history agree with its rows: the levels, the
// processes, and the rows of the view are the rows that the filter takes,
// in their order.
@(private = "file")
history_agrees :: proc(t: ^testing.T, bench: ^Bench, location := #caller_location) {
	history := &bench.history
	levels: [op.Log_Level]u64
	expected_matches := 0
	for number in history.first ..< history.end {
		entry := history_entry(history, number)
		levels[entry.level] += 1
		if entry_matches(history, entry, &bench.filter) {
			testing.expect(t, expected_matches < matches_count(history) && matches_at(history, expected_matches) == number, "a row that the filter takes is not in the view", loc = location)
			expected_matches += 1
		}
	}
	testing.expect_value(t, matches_count(history), expected_matches, loc = location)
	testing.expect(t, levels == history.level_rows, "the counts of the levels are not the rows", loc = location)
	rows: u64
	for index in 0 ..< history.process_count {
		rows += history.processes[history.process_order[index]].rows
		if index > 0 {
			before := name_of_bytes(history.processes[history.process_order[index - 1]].name[:])
			testing.expect(t, before <= name_of_bytes(history.processes[history.process_order[index]].name[:]), "the processes are not in the order of their names", loc = location)
		}
	}
	testing.expect_value(t, rows, u64(history_count(history)), loc = location)
	testing.expect(t, history.bytes_end - history.bytes_first <= HISTORY_TEXT_BYTES, "the rows hold more bytes than the ring", loc = location)
}

// A history of no row: no row in view, the first row 0, no chosen row, and
// a scroll that follows. Each procedure of the view takes it.
@(test)
history_of_no_row :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	testing.expect_value(t, matches_count(history), 0)
	testing.expect_value(t, view_first_row(history, &bench.view, 10), 0)
	testing.expect_value(t, view_chosen_row(history, &bench.view), -1)
	row, exact := matches_row_of(history, 0)
	testing.expect(t, row == 0 && !exact)
	view_scrolled(history, &bench.view, 0, 10)
	testing.expect_value(t, bench.view.follow, Follow_State.Following)
	view_choose(history, &bench.view, 0)
	testing.expect(t, !bench.view.has_chosen, "a view of no row chose a row")
	view_follow_toggle(history, &bench.view, 0)
	testing.expect(t, bench.view.follow == .Paused && bench.view.top == history.end)
	history_leave_oldest(history, &bench.filter, &bench.view)
	testing.expect_value(t, history_count(history), 0)
	history_agrees(t, bench)
}

// history_add refuses each part past the bounds of a row, and changes
// nothing: no head, a text one byte past its bound, a run past the text, a
// run that ends before its start, runs past their bound. A row at each
// bound is taken last.
@(test)
history_add_refuses_a_row_past_its_bounds :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	record := record_of(1, 3, "probe")
	long := make([]u8, ENTRY_TEXT_BYTES_MOST + 1)
	defer delete(long)
	run_past := [1]Entry_Run{{0, 5, .Number}}
	run_inverted := [1]Entry_Run{{3, 2, .Number}}
	runs_past := make([]Entry_Run, ENTRY_RUNS_MOST + 1)
	defer delete(runs_past)
	values_past := make([]u8, op.LOG_FACT_VALUES_MOST + 1)
	defer delete(values_past)
	refused := [?]Entry_Parts {
		{head = nil, text = transmute([]u8)string("text")},
		{head = &record, text = long},
		{head = &record, text = transmute([]u8)string("four"), runs = run_past[:]},
		{head = &record, text = transmute([]u8)string("four"), runs = run_inverted[:]},
		{head = &record, text = transmute([]u8)string("four"), runs = runs_past},
		{head = &record, text = transmute([]u8)string("four"), values = values_past},
	}
	for parts, index in refused {
		testing.expectf(t, !history_add(&bench.history, parts, &bench.filter, &bench.view), "the parts %d are taken", index)
	}
	testing.expect(t, bench.history.end == 0 && bench.history.bytes_end == 0 && bench.history.process_count == 0, "a refused row changed the history")
	runs_most := make([]Entry_Run, ENTRY_RUNS_MOST)
	defer delete(runs_most)
	testing.expect(t, history_add(&bench.history, {head = &record, text = long[:ENTRY_TEXT_BYTES_MOST], runs = runs_most, values = values_past[:op.LOG_FACT_VALUES_MOST]}, &bench.filter, &bench.view))
	history_agrees(t, bench)
}

// One row, then the ring full of rows, then past it: the oldest rows
// leave, one for each new row, and each count stays the count of the kept
// rows.
@(test)
history_keeps_the_newest_rows :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	testing.expect(t, row_add(bench, 0, 0, "kernel", "kernel: boot", .Warning))
	testing.expect(t, history_count(history) == 1 && history.level_rows[.Warning] == 1 && history.process_count == 1)
	entry := history_entry(history, 0)
	testing.expect_value(t, entry_shown_text(history, entry), "boot")
	testing.expect_value(t, entry_text(history, entry), "kernel: boot")
	for sequence in u64(1) ..< HISTORY_CAPACITY {
		testing.expect(t, row_add(bench, sequence, u16(sequence % 5 + 1), "writer", "a line"))
	}
	testing.expect_value(t, history_count(history), HISTORY_CAPACITY)
	testing.expect_value(t, history.first, 0)
	history_agrees(t, bench)
	// One past the ring: the row of the kernel leaves, and its process with
	// it.
	testing.expect(t, row_add(bench, HISTORY_CAPACITY, 1, "writer", "a line"))
	testing.expect_value(t, history.first, 1)
	testing.expect_value(t, history.level_rows[.Warning], 0)
	for index in 0 ..< history.process_count {
		testing.expect(t, name_of_bytes(history.processes[history.process_order[index]].name[:]) != "kernel", "the kernel stays with no row")
	}
	history_agrees(t, bench)
}

// Long texts fill the bytes before the entries: the oldest rows leave, the
// bytes of each kept row are whole, and a row never crosses the end of the
// ring.
@(test)
history_keeps_the_bytes_of_each_row_whole :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	text := make([]u8, ENTRY_TEXT_BYTES_MOST)
	defer delete(text)
	rows := 3 * HISTORY_TEXT_BYTES / ENTRY_TEXT_BYTES_MOST
	for sequence in 0 ..< rows {
		for &value, index in text {
			value = u8('a' + (sequence + index) % 26)
		}
		testing.expect(t, row_add(bench, u64(sequence), 1, "writer", string(text)))
	}
	testing.expect(t, history_count(history) < HISTORY_CAPACITY, "the bytes did not make rows leave")
	for number in history.first ..< history.end {
		entry := history_entry(history, number)
		kept := entry_text(history, entry)
		testing.expect(t, entry.text_start % HISTORY_TEXT_BYTES + u64(entry.text_count) <= HISTORY_TEXT_BYTES, "a row crosses the end of the ring")
		testing.expect_value(t, kept[0], u8('a' + int(entry.number) % 26))
		testing.expect_value(t, kept[len(kept) - 1], u8('a' + (int(entry.number) + len(kept) - 1) % 26))
	}
	history_agrees(t, bench)
}

// The filter: a level, a process, a search with no difference of case, a
// search in the name of the process, and a filter that takes nothing. A new
// row goes into the view only when the filter takes it.
@(test)
filter_takes_the_rows_of_each_condition :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	row_add(bench, 0, 1, "storage", "storage: the block 12 is bad", .Error)
	row_add(bench, 1, 2, "network", "network: link up")
	row_add(bench, 2, 1, "storage", "storage: a write of 4 KiB", .Debug)

	bench.filter.level = .Error
	matches_rebuild(history, &bench.filter)
	testing.expect(t, matches_count(history) == 1 && matches_at(history, 0) == 0)

	bench.filter = {process_chosen = true, process = 1, serial = 101}
	matches_rebuild(history, &bench.filter)
	testing.expect_value(t, matches_count(history), 2)

	bench.filter = {}
	bench.filter.search_count = copy(bench.filter.search[:], "BLOCK")
	matches_rebuild(history, &bench.filter)
	testing.expect(t, matches_count(history) == 1 && matches_at(history, 0) == 0)

	bench.filter.search_count = copy(bench.filter.search[:], "netw")
	matches_rebuild(history, &bench.filter)
	testing.expect(t, matches_count(history) == 1 && matches_at(history, 0) == 1)

	// A search that no row holds, and a search longer than each text.
	bench.filter.search_count = copy(bench.filter.search[:], "nothing holds this")
	matches_rebuild(history, &bench.filter)
	testing.expect_value(t, matches_count(history), 0)
	row_add(bench, 3, 2, "network", "network: link down")
	testing.expect_value(t, matches_count(history), 0)
	history_agrees(t, bench)

	// A count of the search past its bound reads the bound only.
	bench.filter.search_count = SEARCH_BYTES_MOST + 10
	testing.expect_value(t, len(filter_search(&bench.filter)), SEARCH_BYTES_MOST)
	bench.filter.search_count = -1
	testing.expect_value(t, filter_search(&bench.filter), "")

	testing.expect(t, text_contains_without_case("Kernel", "kERN"))
	testing.expect(t, text_contains_without_case("abc", ""))
	testing.expect(t, !text_contains_without_case("", "a"))
	testing.expect(t, !text_contains_without_case("ab", "abc"))
	testing.expect(t, text_contains_without_case("abc", "c"))
}

// Rows leave while a filter is in force: the view loses the rows that
// left, from its front, and keeps the others in their order.
@(test)
rows_leave_while_a_filter_is_in_force :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	bench.filter = {process_chosen = true, process = 1, serial = 101}
	for sequence in u64(0) ..< HISTORY_CAPACITY + 100 {
		row_add(bench, sequence, u16(sequence % 3 + 1), sequence % 3 == 0 ? "alpha" : "beta", "a line")
	}
	history_agrees(t, bench)
	testing.expect(t, matches_at(history, 0) >= history.first, "the view holds a row that left")
}

// A process whose rows all leave: it leaves the list, unless the filter
// names it; then it stays with no row, its next row comes back to its
// place, and a change of the filter frees it.
@(test)
a_process_that_disappears :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	row_add(bench, 0, 7, "short", "a line")
	row_add(bench, 1, 8, "steady", "a line")
	bench.filter = {process_chosen = true, process = 7, serial = 107}
	matches_rebuild(history, &bench.filter)
	history_leave_oldest(history, &bench.filter, &bench.view)
	testing.expect_value(t, history.process_count, 2)
	testing.expect_value(t, matches_count(history), 0)
	row_add(bench, 2, 7, "short", "back")
	testing.expect_value(t, history.process_count, 2)
	testing.expect_value(t, matches_count(history), 1)
	history_leave_oldest(history, &bench.filter, &bench.view)
	history_leave_oldest(history, &bench.filter, &bench.view)
	testing.expect_value(t, history.process_count, 1)
	bench.filter = {}
	history_process_release(history, &bench.filter)
	testing.expect_value(t, history.process_count, 0)
	testing.expect_value(t, history.free_count, 2)
	history_agrees(t, bench)
}

// Follow and pause: a view that follows stays at the newest rows; a scroll
// up pauses it at its first row, which stays while rows come and counts
// them; a scroll to the last row follows again; the button toggles; the
// first row of a paused view that left moves to the oldest row.
@(test)
the_scroll_decides_follow_and_pause :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	view := &bench.view
	VISIBLE :: 10
	for sequence in u64(0) ..< 30 {
		row_add(bench, sequence, 1, "writer", "a line")
	}
	testing.expect_value(t, view_first_row(history, view, VISIBLE), 20)
	row_add(bench, 30, 1, "writer", "a line")
	testing.expect_value(t, view_first_row(history, view, VISIBLE), 21)

	view_scrolled(history, view, 5, VISIBLE)
	testing.expect(t, view.follow == .Paused && view.top == 5)
	row_add(bench, 31, 1, "writer", "a line")
	row_add(bench, 32, 1, "writer", "a line")
	testing.expect_value(t, view_first_row(history, view, VISIBLE), 5)
	testing.expect_value(t, view.new_rows, 2)

	// The last row in view: the view follows, and counts nothing.
	view_scrolled(history, view, matches_count(history) - VISIBLE, VISIBLE)
	testing.expect(t, view.follow == .Following && view.new_rows == 0)
	// Past the last page too.
	view_scrolled(history, view, matches_count(history), VISIBLE)
	testing.expect_value(t, view.follow, Follow_State.Following)

	view_follow_toggle(history, view, 3)
	testing.expect(t, view.follow == .Paused && view.top == 3)
	view_follow_toggle(history, view, 3)
	testing.expect(t, view.follow == .Following && view.new_rows == 0)

	// The first row of the paused view leaves the history.
	view_scrolled(history, view, 0, VISIBLE)
	testing.expect(t, view.follow == .Paused && view.top == 0)
	history_leave_oldest(history, &bench.filter, view)
	history_leave_oldest(history, &bench.filter, view)
	testing.expect_value(t, view_first_row(history, view, VISIBLE), 0)
	// A view of fewer rows than the body follows at each scroll.
	view_scrolled(history, view, 0, 1000)
	testing.expect_value(t, view.follow, Follow_State.Following)
}

// The chosen row stays on its entry while rows come and leave, and no row
// is chosen once it left.
@(test)
the_choice_stays_on_its_row :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	view := &bench.view
	for sequence in u64(0) ..< 5 {
		row_add(bench, sequence, 1, "writer", "a line")
	}
	view_choose(history, view, 2)
	testing.expect(t, view.has_chosen && view.chosen == 2)
	history_leave_oldest(history, &bench.filter, view)
	testing.expect_value(t, view_chosen_row(history, view), 1)
	// A filter that does not take the chosen row: no row of the view.
	bench.filter.level = .Error
	matches_rebuild(history, &bench.filter)
	testing.expect(t, view.has_chosen && view_chosen_row(history, view) == -1)
	bench.filter = {}
	matches_rebuild(history, &bench.filter)
	// The row 1 leaves: the choice stays on the row 2.
	history_leave_oldest(history, &bench.filter, view)
	testing.expect(t, view.has_chosen && view_chosen_row(history, view) == 0)
	history_leave_oldest(history, &bench.filter, view)
	testing.expect(t, !view.has_chosen, "the row that left stays chosen")
	view_choose(history, view, -1)
	testing.expect(t, !view.has_chosen)
	view_choose(history, view, matches_count(history))
	testing.expect(t, !view.has_chosen, "a row past the view is chosen")
}

// The take of the records: a text of three records is one row; a record of
// another writer closes an open text; a level byte that names no level is
// refused and changes nothing; a record of an unknown form says so.
@(test)
take_joins_the_records_of_a_text :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	parts := [3]string{"storage: the first part, ", "the second part, ", "the end"}
	for part, index in parts {
		record := record_of(u64(index), 4, "storage")
		record.text_count = u8(copy(record.text[:], part))
		record.more = index < 2 ? 1 : 0
		if index == 0 {
			record.runs[0] = value_kinds.Value_Run{}
		}
		testing.expect(t, take_record(&bench.take, &record))
	}
	testing.expect_value(t, history_count(history), 1)
	entry := history_entry(history, 0)
	testing.expect_value(t, entry_text(history, entry), "storage: the first part, the second part, the end")
	testing.expect(t, entry.record_count == 3 && entry.form == .Text)

	// An open text, then a record of another writer: two rows.
	open := record_of(3, 4, "storage")
	open.text_count = u8(copy(open.text[:], "open"))
	open.more = 1
	testing.expect(t, take_record(&bench.take, &open))
	other := record_of(4, 5, "network")
	other.text_count = u8(copy(other.text[:], "other"))
	testing.expect(t, take_record(&bench.take, &other))
	testing.expect_value(t, history_count(history), 3)
	testing.expect_value(t, entry_text(history, history_entry(history, 1)), "open")

	// A level byte that names no level: refused, and nothing changed.
	bad := record_of(5, 4, "storage")
	bad.level = transmute(op.Log_Level)u8(255)
	taken := bench.take.records_taken
	testing.expect(t, !take_record(&bench.take, &bad))
	testing.expect(t, bench.take.records_taken == taken && history_count(history) == 3)

	unknown := record_of(6, 4, "storage")
	unknown.form = 200
	testing.expect(t, take_record(&bench.take, &unknown))
	last := history_entry(history, history.end - 1)
	testing.expect(t, last.form == .Unknown_Form && entry_text(history, last) == UNKNOWN_FORM_TEXT)
	history_agrees(t, bench)
}

// The take of the facts with no boot image: a whole fact is its raw form;
// a record after the first of a fact with no first record is one raw row
// after the mark; a fact cut by a record of its own process shows its
// first record raw, after the mark.
@(test)
take_shows_a_fact_raw_without_its_module :: proc(t: ^testing.T) {
	bench := bench_make()
	defer free(bench)
	history := &bench.history
	fact_record :: proc(sequence: u64, part, part_count: u8, value_count: u16) -> op.Log_Record {
		record := record_of(sequence, 6, "probe")
		record.form = u8(op.Log_Record_Form.Fact)
		fact := op.log_record_fact(&record)
		fact.key = 0x1234
		fact.part, fact.part_count, fact.value_count = part, part_count, value_count
		fact.values[0] = 7
		if part + 1 < part_count {
			record.more = 1
		}
		return record
	}
	whole := fact_record(0, 0, 1, 8)
	testing.expect(t, take_record(&bench.take, &whole))
	testing.expect_value(t, history_count(history), 1)
	testing.expect_value(t, history_entry(history, 0).form, Entry_Form.Fact_Raw)

	lone := fact_record(1, 1, 2, 8)
	testing.expect(t, take_record(&bench.take, &lone))
	testing.expect_value(t, history_count(history), 2)
	lone_text := entry_text(history, history_entry(history, 1))
	testing.expect(t, len(lone_text) > len(op.LOG_FACT_JOIN_BROKEN_MARK) && lone_text[:len(op.LOG_FACT_JOIN_BROKEN_MARK)] == op.LOG_FACT_JOIN_BROKEN_MARK)

	first := fact_record(2, 0, 2, op.LOG_FACT_VALUE_CAPACITY)
	testing.expect(t, take_record(&bench.take, &first))
	testing.expect_value(t, history_count(history), 2)
	cut := record_of(3, 6, "probe")
	cut.text_count = u8(copy(cut.text[:], "a text"))
	testing.expect(t, take_record(&bench.take, &cut))
	testing.expect_value(t, history_count(history), 4)
	broken := entry_text(history, history_entry(history, 2))
	testing.expect(t, broken[:len(op.LOG_FACT_JOIN_BROKEN_MARK)] == op.LOG_FACT_JOIN_BROKEN_MARK)
	testing.expect_value(t, entry_text(history, history_entry(history, 3)), "a text")
	history_agrees(t, bench)
}

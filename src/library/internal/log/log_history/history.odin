// The rows of the window of the log (src/md/features/log_window.md): the
// history of the rows that the window keeps, the processes that wrote
// them, the rows that the filter takes, the state of the view, and the
// take of the records that makes the rows.
package log_history

import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/value_kinds"

// The rows that the window keeps, the processes that wrote them, the rows
// that the filter takes, and the state of the view
// (src/md/features/log_window.md). Each procedure here works on memory
// only: no kernel call, so the host tests run them as they are.

// Computed: a row is one record or more, so the window keeps each row that
// the ring of the kernel keeps.
HISTORY_CAPACITY :: op.LOG_RECORD_CAPACITY

// Plan value: the size of one record of the kernel for each row. A log of
// long sentences keeps fewer rows, and the oldest rows leave first, as in
// the ring of the kernel.
HISTORY_TEXT_BYTES :: HISTORY_CAPACITY * size_of(op.Log_Record)

// Format property: one Log operation takes at most LOG_TEXT_BYTES_MOST
// bytes of text, which the kernel cuts in records of LOG_TEXT_CAPACITY
// bytes.
TEXT_JOIN_RECORDS :: (op.LOG_TEXT_BYTES_MOST + op.LOG_TEXT_CAPACITY - 1) / op.LOG_TEXT_CAPACITY

// Format property: the longest text of a row: a joined text, the sentence
// of a fact, or the raw lines of the records of one fact.
ENTRY_TEXT_BYTES_MOST :: max(TEXT_JOIN_RECORDS * op.LOG_TEXT_CAPACITY, module.FACT_SENTENCE_BYTES_MOST, len(op.LOG_FACT_JOIN_BROKEN_MARK) + op.LOG_FACT_RECORDS_MOST * op.LOG_FACT_LINE_BYTES_MOST)
// Format property: the most value runs of a row: each run of each record
// of a joined text, or one run for each field of a fact.
ENTRY_RUNS_MOST :: max(TEXT_JOIN_RECORDS * op.LOG_RUN_CAPACITY, module.FACT_SENTENCE_RUNS_MOST)
ENTRY_BYTES_MOST :: ENTRY_TEXT_BYTES_MOST + op.LOG_FACT_VALUES_MOST + ENTRY_RUNS_MOST * size_of(Entry_Run)
#assert(HISTORY_TEXT_BYTES >= 2 * ENTRY_BYTES_MOST)
#assert(ENTRY_TEXT_BYTES_MOST < 1 << 16) // Entry_Run keeps its places in two bytes.

// Computed: one place of a process for each kept row, and one for the
// process that the filter names when it has no kept row.
PROCESS_PLACES :: HISTORY_CAPACITY + 1

// Plan value: the bytes of the search. A search is a few words that a
// person types; a longer text matches nothing that a row shows on one line.
SEARCH_BYTES_MOST :: 64

// A value run of the text of a row: its bytes and its kind. Packed: the
// runs of a row lie in the ring of bytes, after its text, at any place.
Entry_Run :: struct #packed {
	start: u16,
	end:   u16,
	kind:  value_kinds.Value_Kind,
}

// What the text of a row is.
Entry_Form :: enum u8 {
	Text         = 0, // The text of one record or more of one writer.
	Fact         = 1, // The sentence of a whole fact; the value bytes of the fact follow the text.
	Fact_Raw     = 2, // The raw form of a fact: its module is not in the boot image, its sentence is refused, or its records are not whole.
	Unknown_Form = 3, // A record of a form that the window does not know: the text says so.
}

// One row of the window.
Entry :: struct {
	number:         u64, // The number of the first record of the row in the whole log.
	time:           u64, // Microseconds since the start of the machine.
	key:            u64, // The fact key of a Fact.
	text_start:     u64, // The place of the text in the ring of bytes, from the first byte that the history ever placed.
	own_number:     u32,
	process_serial: u32,
	process_place:  u32, // The place of the process in History.processes.
	text_count:     u32,
	value_count:    u32, // The value bytes of a Fact, after the text.
	run_count:      u32, // The value runs, after the value bytes.
	process:        u16, // The process slot. 0: the kernel.
	shown_from:     u16, // The bytes at the start of the text that repeat the process and ": ".
	thread:         u8,
	record_count:   u8,
	level:          op.Log_Level,
	form:           Entry_Form,
	module_hash:    [32]u8, // The module of a Fact.
}

// What the take of a row gives to history_add.
Entry_Parts :: struct {
	head:         ^op.Log_Record, // The first record of the row.
	level:        op.Log_Level, // The level of the head, which the caller read at the border.
	form:         Entry_Form,
	record_count: int,
	text:         []u8,
	values:       []u8,
	runs:         []Entry_Run,
	key:          u64,
	module_hash:  [32]u8,
}

// A process that has a kept row, with the count of its kept rows. The
// process slot and the process serial name it, as the log scope does: two
// processes with one name are two places.
Process_Place :: struct {
	process: u16,
	serial:  u32,
	rows:    u64, // Its kept rows. 0: the place is free.
	name:    [op.PROCESS_NAME_BYTES_MOST + 1]u8,
}

// The levels that the filter can take, in the order of the filter bar.
Level_Choice :: enum u8 {
	All     = 0,
	Info    = 1,
	Warning = 2,
	Error   = 3,
	Debug   = 4,
}

// The filter of the rows: a row is shown when it passes each condition.
Filter :: struct {
	level:          Level_Choice,
	process_chosen: bool, // false: each process.
	process:        u16,
	serial:         u32,
	search:         [SEARCH_BYTES_MOST]u8,
	search_count:   int, // 0: no search.
}

// The two states of the view (src/md/features/log_window.md, "Follow and
// pause").
Follow_State :: enum u8 {
	Following = 0, // The view shows the newest rows, and moves with each new row.
	Paused    = 1, // The view keeps its first row; the new rows are counted.
}

View :: struct {
	follow:     Follow_State,
	top:        u64, // Paused: the entry number of the first row of the view.
	chosen:     u64, // The entry number of the chosen row.
	has_chosen: bool,
	new_rows:   u64, // Paused: the rows that the filter took since the pause.
}

// The rows, their bytes, their processes and the rows that the filter
// takes. An entry number counts each row that the history ever took, from
// 0: the row n is entries[n % HISTORY_CAPACITY] while first <= n < end.
History :: struct {
	entries:         [HISTORY_CAPACITY]Entry,
	first, end:      u64,
	bytes:           [HISTORY_TEXT_BYTES]u8,
	bytes_first:     u64, // The place of the first byte of the oldest row.
	bytes_end:       u64, // The place after the last byte of the newest row.
	level_rows:      [op.Log_Level]u64, // The kept rows of each level.
	processes:       [PROCESS_PLACES]Process_Place,
	places_used:     int, // The places of processes that a row ever took: past them, no place was used.
	free_places:     [PROCESS_PLACES]u32,
	free_count:      int,
	// The places with a kept row, and the place that the filter names,
	// sorted by name, then slot, then serial: the order of the list of the
	// processes.
	process_order:   [PROCESS_PLACES]u32,
	process_count:   int,
	// The entry numbers of the rows that the filter takes, in their order:
	// the row r of the view is matches[(matches_first + r) % HISTORY_CAPACITY].
	matches:         [HISTORY_CAPACITY]u64,
	matches_first:   u64,
	matches_end:     u64,
}

history_count :: proc "contextless" (history: ^History) -> int {
	return int(history.end - history.first)
}

history_entry :: proc "contextless" (history: ^History, number: u64) -> ^Entry {
	return &history.entries[number % HISTORY_CAPACITY]
}

// entry_text gives the whole text of a row; entry_shown_text drops the
// start that repeats its process.
entry_text :: proc "contextless" (history: ^History, entry: ^Entry) -> string {
	at := entry.text_start % HISTORY_TEXT_BYTES
	return string(history.bytes[at:][:entry.text_count])
}

entry_shown_text :: proc "contextless" (history: ^History, entry: ^Entry) -> string {
	return entry_text(history, entry)[entry.shown_from:]
}

entry_values :: proc "contextless" (history: ^History, entry: ^Entry) -> []u8 {
	at := entry.text_start % HISTORY_TEXT_BYTES + u64(entry.text_count)
	return history.bytes[at:][:entry.value_count]
}

entry_runs :: proc "contextless" (history: ^History, entry: ^Entry) -> []Entry_Run {
	at := entry.text_start % HISTORY_TEXT_BYTES + u64(entry.text_count) + u64(entry.value_count)
	return ([^]Entry_Run)(&history.bytes[at])[:entry.run_count]
}

entry_process_name :: proc "contextless" (history: ^History, entry: ^Entry) -> string {
	return name_of_bytes(history.processes[entry.process_place].name[:])
}

// name_of_bytes gives the text of a name that ends at its first zero byte.
name_of_bytes :: proc "contextless" (bytes: []u8) -> string {
	count := 0
	for count < len(bytes) && bytes[count] != 0 {
		count += 1
	}
	return string(bytes[:count])
}

// repeated_start gives the count of bytes at the start of a text that say
// its process, followed by ": ": "kernel: " in a record of the kernel. The
// column of the process already says it.
repeated_start :: proc "contextless" (name, text: string) -> int {
	if name != "" && len(text) >= len(name) + 2 && text[:len(name)] == name && text[len(name):][:2] == ": " {
		return len(name) + 2
	}
	return 0
}

// level_choice_takes says if a choice of the filter takes a level.
level_choice_takes :: proc "contextless" (choice: Level_Choice, level: op.Log_Level) -> bool {
	switch choice {
	case .All:
		return true
	case .Info:
		return level == .Info
	case .Warning:
		return level == .Warning
	case .Error:
		return level == .Error
	case .Debug:
		return level == .Debug
	}
	return false
}

// ascii_lower gives a byte with an ASCII capital letter as its small letter.
ascii_lower :: proc "contextless" (byte_value: u8) -> u8 {
	return byte_value >= 'A' && byte_value <= 'Z' ? byte_value + ('a' - 'A') : byte_value
}

// text_contains_without_case says if a text holds a part, with no
// difference of case for ASCII letters. An empty part is in each text.
text_contains_without_case :: proc "contextless" (text, part: string) -> bool {
	if len(part) > len(text) {
		return false
	}
	for start in 0 ..= len(text) - len(part) {
		same := true
		for index in 0 ..< len(part) {
			if ascii_lower(text[start + index]) != ascii_lower(part[index]) {
				same = false
				break
			}
		}
		if same {
			return true
		}
	}
	return false
}

filter_search :: proc "contextless" (filter: ^Filter) -> string {
	return string(filter.search[:clamp(filter.search_count, 0, SEARCH_BYTES_MOST)])
}

// entry_matches says if the filter takes a row: its level, its process,
// and the search in its text or in the name of its process.
entry_matches :: proc "contextless" (history: ^History, entry: ^Entry, filter: ^Filter) -> bool {
	if !level_choice_takes(filter.level, entry.level) {
		return false
	}
	if filter.process_chosen && (entry.process != filter.process || entry.process_serial != filter.serial) {
		return false
	}
	search := filter_search(filter)
	if search == "" {
		return true
	}
	return text_contains_without_case(entry_text(history, entry), search) || text_contains_without_case(entry_process_name(history, entry), search)
}

matches_count :: proc "contextless" (history: ^History) -> int {
	return int(history.matches_end - history.matches_first)
}

// matches_at gives the entry number of a row of the view. The caller gives
// a row below matches_count.
matches_at :: proc "contextless" (history: ^History, row: int) -> u64 {
	return history.matches[(history.matches_first + u64(row)) % HISTORY_CAPACITY]
}

// matches_row_of gives the first row of the view whose entry number is at
// least number, and if that row is the entry itself. A number past the
// last row gives matches_count.
matches_row_of :: proc "contextless" (history: ^History, number: u64) -> (row: int, exact: bool) {
	low, high := 0, matches_count(history)
	for low < high {
		middle := low + (high - low) / 2
		if matches_at(history, middle) < number {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low, low < matches_count(history) && matches_at(history, low) == number
}

// matches_rebuild builds the rows of the view again for a new filter: once
// for each change of the filter, never for a frame.
matches_rebuild :: proc "contextless" (history: ^History, filter: ^Filter) {
	history.matches_first, history.matches_end = 0, 0
	for number in history.first ..< history.end {
		if entry_matches(history, history_entry(history, number), filter) {
			history.matches[history.matches_end % HISTORY_CAPACITY] = number
			history.matches_end += 1
		}
	}
}

// process_order_less orders two places of processes by name, then slot,
// then serial.
@(private = "file")
process_order_less :: proc "contextless" (history: ^History, first, second: u32) -> bool {
	a, b := &history.processes[first], &history.processes[second]
	a_name, b_name := name_of_bytes(a.name[:]), name_of_bytes(b.name[:])
	if a_name != b_name {
		return a_name < b_name
	}
	if a.process != b.process {
		return a.process < b.process
	}
	return a.serial < b.serial
}

// process_place_of gives the place of the process of a record, and takes a
// free place for a process that has no place. The table holds a place for
// each kept row and one for the process that the filter names, so a new
// row always finds one.
@(private = "file")
process_place_of :: proc "contextless" (history: ^History, record: ^op.Log_Record) -> u32 {
	for index in 0 ..< history.process_count {
		place := history.process_order[index]
		counted := &history.processes[place]
		if counted.process == record.process && counted.serial == record.process_serial {
			return place
		}
	}
	place: u32
	if history.free_count > 0 {
		history.free_count -= 1
		place = history.free_places[history.free_count]
	} else {
		place = u32(history.places_used)
		history.places_used += 1
	}
	history.processes[place] = {process = record.process, serial = record.process_serial, name = record.name}
	// The list stays sorted: the new place goes before the first place
	// that it precedes.
	at := 0
	for at < history.process_count && !process_order_less(history, place, history.process_order[at]) {
		at += 1
	}
	copy(history.process_order[at + 1:history.process_count + 1], history.process_order[at:history.process_count])
	history.process_order[at] = place
	history.process_count += 1
	return place
}

// process_place_leave frees the place of a process whose last kept row left.
@(private = "file")
process_place_leave :: proc "contextless" (history: ^History, place: u32) {
	for index in 0 ..< history.process_count {
		if history.process_order[index] == place {
			copy(history.process_order[index:history.process_count - 1], history.process_order[index + 1:history.process_count])
			history.process_count -= 1
			break
		}
	}
	history.processes[place] = {}
	history.free_places[history.free_count] = place
	history.free_count += 1
}

// filter_names_place says if the filter chose the process of a place.
@(private = "file")
filter_names_place :: proc "contextless" (filter: ^Filter, counted: ^Process_Place) -> bool {
	return filter.process_chosen && filter.process == counted.process && filter.serial == counted.serial
}

// history_process_release frees the place of a process that has no kept
// row and that the filter does not name: the filter kept it in the list
// while it named it. The caller calls it after each change of the process
// of the filter.
history_process_release :: proc "contextless" (history: ^History, filter: ^Filter) {
	for index := history.process_count - 1; index >= 0; index -= 1 {
		place := history.process_order[index]
		counted := &history.processes[place]
		if counted.rows == 0 && !filter_names_place(filter, counted) {
			process_place_leave(history, place)
		}
	}
}

// history_leave_oldest removes the oldest row: its counts, its process when
// it was its last row, its place in the view, and the choice of the view
// when it was the chosen row. The process that the filter names stays in
// the list with no row: the filter still names it, and its next row goes
// to its place.
history_leave_oldest :: proc "contextless" (history: ^History, filter: ^Filter, view: ^View) {
	if history.first == history.end {
		return
	}
	number := history.first
	entry := history_entry(history, number)
	history.level_rows[entry.level] -= 1
	counted := &history.processes[entry.process_place]
	counted.rows -= 1
	if counted.rows == 0 && !filter_names_place(filter, counted) {
		process_place_leave(history, entry.process_place)
	}
	if history.matches_first < history.matches_end && history.matches[history.matches_first % HISTORY_CAPACITY] == number {
		history.matches_first += 1
	}
	if view.has_chosen && view.chosen == number {
		view.has_chosen = false
	}
	history.first += 1
	history.bytes_first = history.first < history.end ? history_entry(history, history.first).text_start : history.bytes_end
}

// history_add keeps a new row. The oldest rows leave first when the
// entries or the bytes have no room. The row goes into the view when the
// filter takes it; a paused view counts it. false: the parts of the row
// pass the bounds of a row, which the take of the window never gives, and
// nothing changed.
history_add :: proc "contextless" (history: ^History, parts: Entry_Parts, filter: ^Filter, view: ^View) -> bool {
	if parts.head == nil || len(parts.text) > ENTRY_TEXT_BYTES_MOST || len(parts.values) > op.LOG_FACT_VALUES_MOST || len(parts.runs) > ENTRY_RUNS_MOST {
		return false
	}
	for run in parts.runs {
		if run.start > run.end || int(run.end) > len(parts.text) {
			return false
		}
	}
	size := u64(len(parts.text) + len(parts.values) + len(parts.runs) * size_of(Entry_Run))
	// The bytes of one row are in one piece: a row that would cross the
	// end of the ring starts at its start, and the bytes left at the end
	// stay unused.
	start := history.bytes_end
	if offset := start % HISTORY_TEXT_BYTES; offset + size > HISTORY_TEXT_BYTES {
		start += HISTORY_TEXT_BYTES - offset
	}
	for history.end - history.first >= HISTORY_CAPACITY || history.first < history.end && start + size - history.bytes_first > HISTORY_TEXT_BYTES {
		history_leave_oldest(history, filter, view)
	}
	if history.first == history.end {
		history.bytes_first = start
	}
	at := start % HISTORY_TEXT_BYTES
	written := u64(copy(history.bytes[at:], parts.text))
	written += u64(copy(history.bytes[at + written:], parts.values))
	runs := ([^]Entry_Run)(&history.bytes[at + written])
	for run, index in parts.runs {
		runs[index] = run
	}
	history.bytes_end = start + size
	record := parts.head
	place := process_place_of(history, record)
	history.processes[place].rows += 1
	number := history.end
	entry := history_entry(history, number)
	entry^ = {
		number         = record.sequence,
		time           = record.time,
		key            = parts.key,
		text_start     = start,
		own_number     = record.own_number,
		process_serial = record.process_serial,
		process_place  = place,
		text_count     = u32(len(parts.text)),
		value_count    = u32(len(parts.values)),
		run_count      = u32(len(parts.runs)),
		process        = record.process,
		thread         = record.thread,
		record_count   = u8(clamp(parts.record_count, 1, 255)),
		level          = parts.level,
		form           = parts.form,
		module_hash    = parts.module_hash,
	}
	entry.shown_from = u16(repeated_start(name_of_bytes(record.name[:]), string(parts.text)))
	history.end += 1
	history.level_rows[parts.level] += 1
	if entry_matches(history, entry, filter) {
		history.matches[history.matches_end % HISTORY_CAPACITY] = number
		history.matches_end += 1
		if view.follow == .Paused {
			view.new_rows += 1
		}
	}
	return true
}

// view_first_row gives the first row of the view for a body of visible
// rows: the newest rows while it follows; while it is paused, the row of
// its first entry, or the next row that the filter keeps, at most the
// first row of the last page.
view_first_row :: proc "contextless" (history: ^History, view: ^View, visible: int) -> int {
	last_page := max(matches_count(history) - max(visible, 1), 0)
	switch view.follow {
	case .Following:
		return last_page
	case .Paused:
		row, _ := matches_row_of(history, view.top)
		return min(row, last_page)
	}
	return last_page
}

// view_scrolled takes the first row of the view after an action of the
// reader: a view that shows the last row follows, and another one is
// paused at its first row.
view_scrolled :: proc "contextless" (history: ^History, view: ^View, first_row, visible: int) {
	count := matches_count(history)
	if first_row + max(visible, 1) >= count {
		view.follow = .Following
		view.new_rows = 0
		return
	}
	if view.follow == .Following {
		view.new_rows = 0
	}
	view.follow = .Paused
	view.top = matches_at(history, max(first_row, 0))
}

// view_follow_toggle answers the button Follow: a paused view goes to the
// newest rows; a view that follows pauses at its first row.
view_follow_toggle :: proc "contextless" (history: ^History, view: ^View, first_row: int) {
	view.new_rows = 0
	switch view.follow {
	case .Paused:
		view.follow = .Following
	case .Following:
		view.follow = .Paused
		// A view of no row pauses before the next row that comes.
		view.top = matches_count(history) == 0 ? history.end : matches_at(history, clamp(first_row, 0, matches_count(history) - 1))
	}
}

// view_chosen_row gives the row of the chosen entry in the view, or -1:
// no row is chosen, or the filter does not take it.
view_chosen_row :: proc "contextless" (history: ^History, view: ^View) -> int {
	if !view.has_chosen {
		return -1
	}
	row, exact := matches_row_of(history, view.chosen)
	return exact ? row : -1
}

// view_choose chooses the row of the view at a place; a place out of the
// rows chooses nothing.
view_choose :: proc "contextless" (history: ^History, view: ^View, row: int) {
	if row < 0 || row >= matches_count(history) {
		view.has_chosen = false
		return
	}
	view.chosen, view.has_chosen = matches_at(history, row), true
}

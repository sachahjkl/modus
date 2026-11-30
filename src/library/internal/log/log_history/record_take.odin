package log_history

import "modus:contract/enum_word"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/value_kinds"

// The take of the records: each record that the window reads becomes a
// part of a row, and each whole text or whole fact becomes a row of the
// history (src/md/features/log_window.md, "Subtle points"). The sentence of
// a fact is written here, once; a frame renders nothing.

// The text of one writer that waits for its next record: a record with
// more opens it, and the next record of the same writer and thread
// continues it.
Text_Join :: struct {
	open:      bool,
	head:      op.Log_Record, // The first record of the text.
	level:     op.Log_Level,
	next:      u64, // The number of the record that continues the text.
	records:   int,
	bytes:     [TEXT_JOIN_RECORDS * op.LOG_TEXT_CAPACITY]u8,
	count:     int,
	runs:      [TEXT_JOIN_RECORDS * op.LOG_RUN_CAPACITY]Entry_Run,
	run_count: int,
}

// The records of the fact that the join holds open: a fact that the window
// cannot render, or cannot join, shows them raw.
Fact_Records :: struct {
	records: [op.LOG_FACT_RECORDS_MOST]op.Log_Record,
	levels:  [op.LOG_FACT_RECORDS_MOST]op.Log_Level,
	count:   int,
}

// What the window takes: the history, the filter and the view that a new
// row changes, the joins in progress, and the search of the module of a
// fact.
Take_State :: struct {
	history:       ^History,
	filter:        ^Filter,
	view:          ^View,
	// The module file of the boot image with a hash, checked, or nil. nil:
	// each fact shows its raw form.
	fact_module:   proc "contextless" (hash: [32]u8) -> []u8,
	records_taken: u64, // The records that the window took: each record whose level byte names a level.
	text_join:     Text_Join,
	fact_join:     op.Log_Fact_Join,
	fact_records:  Fact_Records,
	// The rows that history_add refused. The take never gives a row past
	// the bounds of a row, so a count that is not 0 is a fault of the
	// window, which it shows as records that it did not read.
	rows_refused:  u64,
}

// The sentence of a fact and the raw lines of a fact are written here, not
// on the stack, which is too small for them.
@(private = "file")
entry_text_scratch: [ENTRY_TEXT_BYTES_MOST]u8
@(private = "file")
entry_runs_scratch: [ENTRY_RUNS_MOST]Entry_Run

UNKNOWN_FORM_TEXT :: "a record of an unknown form"

@(private = "file")
row_add :: proc "contextless" (take: ^Take_State, parts: Entry_Parts) {
	if !history_add(take.history, parts, take.filter, take.view) {
		take.rows_refused += 1
	}
}

// text_join_close makes the row of the open text.
@(private = "file")
text_join_close :: proc "contextless" (take: ^Take_State) {
	join := &take.text_join
	if !join.open {
		return
	}
	join.open = false
	row_add(take, {head = &join.head, level = join.level, form = .Text, record_count = join.records, text = join.bytes[:join.count], runs = join.runs[:join.run_count]})
}

// text_join_add adds the text and the value runs of a record to the open
// text.
@(private = "file")
text_join_add :: proc "contextless" (join: ^Text_Join, record: ^op.Log_Record) {
	text_count := min(int(record.text_count), len(record.text))
	base := join.count
	for index in 0 ..< min(int(record.run_count), len(record.runs)) {
		start, end, kind, ok := value_kinds.value_run_in_text(record.runs[index], text_count)
		if ok && join.run_count < len(join.runs) {
			join.runs[join.run_count] = {u16(base + start), u16(base + end), kind}
			join.run_count += 1
		}
	}
	join.count += copy(join.bytes[join.count:], record.text[:text_count])
	join.records += 1
	join.next = record.sequence + 1
}

// fact_raw_row makes the row of one record of a fact that the window cannot
// join: the mark, then its part of the line of the serial port.
@(private = "file")
fact_raw_row :: proc "contextless" (take: ^Take_State, record: ^op.Log_Record, level: op.Log_Level) {
	count := copy(entry_text_scratch[:], op.LOG_FACT_JOIN_BROKEN_MARK)
	raw: [op.LOG_FACT_LINE_BYTES_MOST]u8
	count += copy(entry_text_scratch[count:], raw[:op.log_fact_line(op.log_record_fact(record), &raw, false)])
	row_add(take, {head = record, level = level, form = .Fact_Raw, record_count = 1, text = entry_text_scratch[:count]})
}

// fact_records_broken shows each record of the open fact raw, after the
// mark, and forgets them.
@(private = "file")
fact_records_broken :: proc "contextless" (take: ^Take_State) {
	held := &take.fact_records
	for index in 0 ..< held.count {
		fact_raw_row(take, &held.records[index], held.levels[index])
	}
	held.count = 0
}

// fact_whole_row makes the row of a whole fact: its sentence with its
// value bytes, or the raw lines of its records joined, as the serial port
// writes them, when the image has no module for it or refuses its
// sentence.
@(private = "file")
fact_whole_row :: proc "contextless" (take: ^Take_State) {
	held := &take.fact_records
	if held.count == 0 {
		return
	}
	head := &held.records[0]
	fact := op.log_record_fact(head)
	values := take.fact_join.values[:take.fact_join.value_count]
	file: []u8
	if take.fact_module != nil {
		file = take.fact_module(fact.module_hash)
	}
	if file != nil {
		sentence_runs: [module.FACT_SENTENCE_RUNS_MOST]value_kinds.Value_Run_In_Call
		written, run_count, refusal := module.fact_sentence_write(file, fact.key, values, entry_text_scratch[:module.FACT_SENTENCE_BYTES_MOST], sentence_runs[:])
		if refusal == .None {
			kept := 0
			for run in sentence_runs[:run_count] {
				kind, kind_ok := value_kinds.value_kind_of(run.kind)
				if kind_ok && kind != .None {
					entry_runs_scratch[kept] = {run.start, run.start + run.length, kind}
					kept += 1
				}
			}
			row_add(take, {head = head, level = held.levels[0], form = .Fact, record_count = held.count, text = entry_text_scratch[:written], values = values, runs = entry_runs_scratch[:kept], key = fact.key, module_hash = fact.module_hash})
			held.count = 0
			return
		}
	}
	count := 0
	for index in 0 ..< held.count {
		raw: [op.LOG_FACT_LINE_BYTES_MOST]u8
		count += copy(entry_text_scratch[count:], raw[:op.log_fact_line(op.log_record_fact(&held.records[index]), &raw, index > 0)])
	}
	row_add(take, {head = head, level = held.levels[0], form = .Fact_Raw, record_count = held.count, text = entry_text_scratch[:count]})
	held.count = 0
}

// take_record takes one record that the window read, in the order of the
// log. The record is in memory that the kernel writes: its level byte
// becomes the enum at this one place, and a byte that names no level gives
// false, and the caller counts the record as one that the window did not
// read.
take_record :: proc "contextless" (take: ^Take_State, record: ^op.Log_Record) -> bool {
	level, level_ok := enum_word.member_of_word(op.Log_Level, u64(transmute(u8)record.level))
	if !level_ok {
		return false
	}
	take.records_taken += 1
	form, form_known := op.log_record_form(record)
	writer := op.log_fact_writer(record)
	// A record that does not continue the open text closes it: the text of
	// one writer is in records that follow each other.
	join := &take.text_join
	if join.open && (!form_known || form != .Text || op.log_fact_writer(&join.head) != writer || join.head.thread != record.thread || record.sequence != join.next) {
		text_join_close(take)
	}
	if !form_known {
		if take.fact_join.open && op.log_fact_join_other_record(&take.fact_join, record.sequence, writer) != .None {
			fact_records_broken(take)
		}
		row_add(take, {head = record, level = level, form = .Unknown_Form, record_count = 1, text = transmute([]u8)string(UNKNOWN_FORM_TEXT)})
		return true
	}
	switch form {
	case .Text:
		if take.fact_join.open && op.log_fact_join_other_record(&take.fact_join, record.sequence, writer) != .None {
			fact_records_broken(take)
		}
		if !join.open {
			join^ = {open = true, head = record^, level = level}
		}
		text_join_add(join, record)
		if record.more == 0 || join.records == TEXT_JOIN_RECORDS {
			text_join_close(take)
		}
	case .Fact:
		was_open := take.fact_join.open
		whole, fault := op.log_fact_join_take(&take.fact_join, op.log_fact_part_of_record(record, record.sequence))
		if fault != .None && was_open {
			fact_records_broken(take)
		}
		held := &take.fact_records
		if whole || take.fact_join.open {
			if !was_open || fault != .None {
				held.count = 0
			}
			held.records[held.count], held.levels[held.count] = record^, level
			held.count += 1
			if whole {
				fact_whole_row(take)
			}
		} else {
			// The record starts no fact and continues none.
			fact_raw_row(take, record, level)
		}
	}
	return true
}

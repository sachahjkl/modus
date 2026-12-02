package log

import "base:intrinsics"
import "internal:log/scope_rules"
import "modus:contract/isolated"
import op "modus:contract/operation"
import "driver:principals"
import "modus:system"

// log.follow: the records of the principal of the reader from the next
// one on, as a record output of this service, which the console reads as
// a Stream (src/md/features/log_facts.md, "The frequent tasks").
//
// **Who reads it.** A reader wires `log.follow` through its connection to
// this service, with the end Connected, which the root service gives only
// to a caller that acts for the principal (src/md/features/module_outputs.md,
// "The wiring and its rights"). The record output is By_Principal: the
// wiring service names the principal of the reader on each ring, and the
// pump writes each settled record of a principal to the rings of that
// principal only, with its scope number (principal_scope.odin). A record
// of no principal reaches no follower.
//
// **The loss.** The log of the kernel stays lossy below it. When the
// kernel wrote over records before this service wrote them into follow,
// the service writes a gap record of their count in their place
// (system.output_gap), so the follower sees each loss where it is, and the
// number of the next row says the same.
//
// **The pace.** This service serves every caller, and never waits for a
// follower: each write goes with no wait and a deadline of now. A full ring
// of the pace Writer_Chooses refuses the write, and the service keeps its
// place and writes the same record at its next pass: a slow follower holds
// the rows of each follower, never the service. Past the capacity of the
// whole log, the kernel writes over what waits, and each follower reads a
// gap. A ring of the pace Never_Holds_Writer refuses the record for its
// reader alone, who reads a gap record of its own. The service passes at
// each record of the log, at each call, at each new end, and at each read
// of a follower whose full ring refused a row (system.wait_output_room in
// main.odin): a follower that drains its ring gets the row that waited, or
// its gap, with no new record of the log.

// The words of the main wait of this service, besides the rings of follow:
// the event word; the window, its completions with their flag and the two
// words of the event of its surface; the log; the wiring ring and its flag;
// the service ring and each of its connections, each with its flag.
MAIN_WAIT_WORDS_BESIDE_FOLLOW :: 1 + 4 + 1 + 2 + 2 * (1 + isolated.SERVICE_CONNECTION_CAPACITY)
// The places of the main wait: the words beside follow, and each full ring
// of follow, one for each place of the table of the ends of this process,
// so no ring waits for a wake for another cause. They grow with that table
// (log_wait_follow_the_ends).
log_wait: system.Growing_Wait_Set

// log_wait_follow_the_ends grows the places of the main wait to the table
// of the ends. A growth that the budget does not pay keeps the places: the
// rings past them wait for the next record of the log.
log_wait_follow_the_ends :: proc "contextless" () {
	_ = system.wait_set_grow(&log_wait, MAIN_WAIT_WORDS_BESIDE_FOLLOW + system.stream_end_places() * system.OUTPUT_ROOM_WAIT_WORDS)
}

// One row of log.follow: one record of the whole log, as records() gives
// it, with no byte that no field names. A fact has no text, as in
// records(): fact_records() gives its values.
Follow_Row :: struct {
	number:     i64, // The number of the record among the records of the principal of the reader, from 0.
	time:       i64, // Microseconds since the start of the machine.
	slot:       i64, // The slot of the process. 0: the kernel.
	process:    [32]u8, // The name of the process, or "kernel".
	level:      op.Log_Level,
	form:       op.Log_Record_Form,
	continues:  u8, // 1: the text, or the fact of several records, goes on in the next row.
	runs:       u8, // The count of the value runs of the text: value_runs() gives them.
	text_count: u32, // The bytes of the text.
	text:       [168]u8, // op.LOG_TEXT_CAPACITY.
}
#assert(size_of(Follow_Row) == 232)
#assert(op.LOG_TEXT_CAPACITY == 168)

// The records of the principal of the reader, from the next one on, for a
// caller that acts for the principal: `log.follow |> where(level = Warning)`.
follow: system.Record_Output(Follow_Row, .By_Principal)

// The number of the next record of the whole log that follow writes.
follow_next: u64
// The next scope number of each principal that follow expects to emit. When
// the settle pass wraps past follow_next and overwrites record_principals
// slots before follow drains them, comparing place.scope_number against this
// cursor recovers the exact lost count for that principal alone.
follow_principal_next: [principals.PRINCIPAL_CAPACITY]u64

// follow_row_of gives the row of one record, through the borders of its
// form and its level (record_borders): a record of a byte that names no
// member gives no row, and counts as lost, as in records().
follow_row_of :: proc "contextless" (number: u64, record: ^op.Log_Record) -> (row: Follow_Row, ok: bool) {
	form, level := record_borders(record) or_return
	row = {
		number    = i64(number),
		time      = i64(record.time),
		slot      = i64(record.process),
		level     = level,
		form      = form,
		continues = record.more != 0 ? 1 : 0,
	}
	copy(row.process[:len(row.process) - 1], system.name_of(record.name[:]))
	switch form {
	case .Text:
		count := min(int(record.text_count), len(row.text))
		copy(row.text[:], record.text[:count])
		row.text_count = u32(count)
		row.runs = record.run_count
	case .Fact:
	}
	return row, true
}

// follow_lost_count says the loss of `count` records of a principal to the
// rings of that principal only, with its serial and its counts: no follower
// learns a loss, or a count, of another principal.
@(private = "file")
follow_lost_count :: proc "contextless" (principal: u64, count: u64) {
	for left := count; left > 0; {
		step := u32(min(left, u64(max(u32))))
		system.output_gap_principal(&follow, principal, step)
		left -= u64(step)
	}
}

// follow_pump writes the settled records that follow did not write yet,
// each to the rings of its principal with its scope number, until the
// first one that a ring of its principal refuses. With no follower, the
// next one joins from the next record.
//
// A record that the kernel wrote over after the pass settled it is a loss
// of its principal, said to that principal. A record that the kernel wrote
// over before the pass read it has no principal, and no scope number: no
// follower's numbers miss it (principal_scope.odin).
follow_pump :: proc "contextless" () {
	if !system.output_read_by(&follow) {
		follow_next = settled_next
		for index in 0 ..< principals.PRINCIPAL_CAPACITY {
			follow_principal_next[index] = scope_counts[index]
		}
		return
	}
	for follow_next < settled_next {
		place, settled := record_settled(follow_next)
		if !settled || !place.known || place.principal >= principals.PRINCIPAL_CAPACITY {
			follow_next += 1
			continue
		}
		record, whole := record_copy(follow_next)
		row, row_ok := follow_row_of(place.scope_number, &record)
		action, target := scope_rules.follow_record_decide(settled, place.known, place.principal, whole, row_ok)
		switch action {
		case .Skip:
			follow_next += 1
		case .Emit_Gap:
			// Written over after the pass (including any earlier records of
			// this principal whose record_principals slots were also
			// overwritten), or a byte that names no member: a loss of its
			// principal only.
			missing := scope_rules.follow_missing_count(follow_principal_next[target], place.scope_number)
			follow_lost_count(target, missing + 1)
			follow_principal_next[target] = place.scope_number + 1
			follow_next += 1
		case .Write:
			if missing := scope_rules.follow_missing_count(follow_principal_next[target], place.scope_number); missing > 0 {
				follow_lost_count(target, missing)
				follow_principal_next[target] = place.scope_number
			}
			status := system.output_write_principal(&follow, target, row, wait = false, deadline = system.time())
			if !scope_rules.follow_after_write(status) {
				// The same record at the next pass: its place is kept, and
				// follow_principal_next[target] already holds place.scope_number
				// so the gap above is never emitted twice.
				return
			}
			follow_principal_next[target] = place.scope_number + 1
			follow_next += 1
		}
	}
}

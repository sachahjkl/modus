// The closes that the principal asks of the processes of the rows of a
// start policy, as the root service keeps them for Row_Stop_Asker
// (src/md/features/supervision.md, "A needed row that a principal closed
// does not escalate"). A pure part, which the host tests: the root service
// holds the one table and calls these procedures in its loop.
package principal_closes

import "modus:contract/call_outcome"
import "modus:contract/root_ring"
import "modus:contract/start_list"

// Who asked the first stop of a process that the root service started. The
// first ask is set once and never changes: a close that comes after another
// stop was asked, by the root service, by another process or by the end of
// a terminal, is not the cause of that stop.
First_Stop_Ask :: enum u8 {
	None      = 0, // No stop was asked of the process yet.
	Principal = 1, // The principal closed its window, or the window of its terminal.
	Other     = 2, // The root service, a process with the right Stop, or the end of the terminal of the process.
}

// close_marks says if the close of a window marks its process: only when
// no stop was asked of it before and it still runs. The compositor sends
// the stop of a close at the answer of the process or at a bound, so the
// stop can come after the process faulted, or after another stop.
close_marks :: proc "contextless" (first_ask: First_Stop_Ask, process_stopped: bool) -> bool {
	return first_ask == .None && !process_stopped
}

// writer_close_marks says if the close of the window of a terminal marks
// its writer as closed by the principal too, at the close, before any stop:
// the close asked the first stop of the terminal, and no stop was asked of
// the writer, which still runs. A writer that then stops itself, as a
// console does when its terminal ends, was closed all the same.
writer_close_marks :: proc "contextless" (terminal_first_ask: First_Stop_Ask, writer_first_ask: First_Stop_Ask, writer_stopped: bool) -> bool {
	return terminal_first_ask == .Principal && close_marks(writer_first_ask, writer_stopped)
}

// The handles, as the start policy that runs holds them, of the processes
// of its rows that the principal closed, from the mark to the answer of
// Row_Stop_Asker. Computed: a mark exists only for a process that runs, or
// that stopped and whose stop the start policy did not ask about yet, and
// whose handle the start policy holds; the start policy asks before it
// closes the handle and starts the row again, and holds one handle for each
// row that it started, and handle_take gives each number to one entry only;
// launch empties the table. So the marks are at most the rows of one list,
// start_list.ROW_CAPACITY.
Table :: struct {
	handles: [start_list.ROW_CAPACITY]u64, // 0: a free place.
}

// What a mark did.
Mark_Result :: enum u8 {
	Marked         = 0,
	Already_Marked = 1, // The handle was in the table: nothing changed.
	No_Handle      = 2, // The start policy holds no handle of the process: nothing to keep.
	// No free place: the rule of the table makes it unreachable. The root
	// service writes a fact, and the start policy reads the stop as no close.
	Table_Full     = 3,
}

// mark keeps the handle of a process that the principal closed.
mark :: proc "contextless" (table: ^Table, handle: u64) -> Mark_Result {
	if handle == 0 {
		return .No_Handle
	}
	free_place := -1
	for kept, place in table.handles {
		if kept == handle {
			return .Already_Marked
		}
		if kept == 0 && free_place < 0 {
			free_place = place
		}
	}
	if free_place < 0 {
		return .Table_Full
	}
	table.handles[free_place] = handle
	return .Marked
}

// forget removes a handle: at the answer of Row_Stop_Asker, and at each
// new give of the same handle number to the start policy, as the kernel
// gives a number again after the start policy closed it.
forget :: proc "contextless" (table: ^Table, handle: u64) -> (was_marked: bool) {
	if handle == 0 {
		return false
	}
	for &kept in table.handles {
		if kept == handle {
			kept = 0
			was_marked = true
		}
	}
	return
}

// handle_take keeps the handle that the start policy holds of the process
// of the entry slot_index; handles holds the handle of each entry, 0 for
// none. The kernel gives a number again after the start policy closed it:
// another entry with that number names an older process and loses it, and
// a mark of the number, or of the handle that the entry held before, names
// an older process too, so both are forgotten. A given handle of 0 or an
// entry out of the slice changes nothing.
handle_take :: proc "contextless" (table: ^Table, handles: []u64, slot_index: int, given: u64) {
	if given == 0 || slot_index < 0 || slot_index >= len(handles) {
		return
	}
	for &held in handles {
		if held == given {
			held = 0
		}
	}
	forget(table, handles[slot_index])
	forget(table, given)
	handles[slot_index] = given
}

// launch empties the table and takes each handle from the entries at the
// start of a start policy: a process that outlived the start policy before
// it, past the hang bound, brings none of its numbers into the new one.
launch :: proc "contextless" (table: ^Table, handles: []u64) {
	table^ = {}
	for &held in handles {
		held = 0
	}
}

// answer runs Row_Stop_Asker: the border of the request, then who asked
// the stop of the process of the handle values[4]. The answer forgets the
// mark. A sender that is not the start policy that the root service waits
// for gets Not_A_Principal and changes nothing, so a rescue starts as
// before. Each word but values[4] must be 0.
answer :: proc "contextless" (table: ^Table, sender_is_the_start_policy: bool, request: [7]u64) -> (outcome: call_outcome.Call_Outcome, values: [7]u64) {
	for word, index in request {
		if index != 4 && word != 0 {
			return .Argument_Refused, root_ring.word_refusal(.Row_Stop_Asker, i64(index) + 1, word, 0)
		}
	}
	asker := start_list.Stop_Asker.Not_A_Principal
	if sender_is_the_start_policy && forget(table, request[4]) {
		asker = .Principal
	}
	return .Succeeded, {0 = u64(asker)}
}

#+build !freestanding
package principal_closes

import "core:testing"
import "modus:contract/call_outcome"
import "modus:contract/start_list"

// Each reserved word of a request that is not 0 is refused, the largest
// too, and the refusal forgets no mark.
@(test)
a_reserved_word_is_refused :: proc(t: ^testing.T) {
	table: Table
	testing.expect_value(t, mark(&table, 7), Mark_Result.Marked)
	for index in ([?]int{0, 1, 2, 3, 5, 6}) {
		for word in ([?]u64{1, max(u64)}) {
			request: [7]u64
			request[4] = 7
			request[index] = word
			outcome, values := answer(&table, true, request)
			testing.expect_value(t, outcome, call_outcome.Call_Outcome.Argument_Refused)
			testing.expect(t, values != ([7]u64{}), "a refusal has its record")
		}
	}
	testing.expect_value(t, table.handles[0], 7)
}

// A sender that is not the start policy that runs gets Not_A_Principal and
// keeps the mark; the handle 0 is never a close; the answer forgets the
// mark, so a second answer is Not_A_Principal.
@(test)
the_answer_forgets_the_mark :: proc(t: ^testing.T) {
	table: Table
	testing.expect_value(t, mark(&table, 9), Mark_Result.Marked)
	outcome, values := answer(&table, false, {4 = 9})
	testing.expect_value(t, outcome, call_outcome.Call_Outcome.Succeeded)
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
	testing.expect_value(t, table.handles[0], 9)
	_, values = answer(&table, true, {4 = 0})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
	_, values = answer(&table, true, {4 = 9})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Principal))
	_, values = answer(&table, true, {4 = 9})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
	testing.expect(t, table == Table{}, "the answer left a mark")
}

// A mark of the handle 0 keeps nothing, a second mark of one handle changes
// nothing, a full table refuses one more handle and keeps each one before,
// a forget frees a place, and an empty table (the start of a start policy)
// answers no close.
@(test)
the_marks_of_the_table :: proc(t: ^testing.T) {
	table: Table
	testing.expect_value(t, mark(&table, 0), Mark_Result.No_Handle)
	testing.expect(t, table == Table{}, "the handle 0 took a place")
	testing.expect_value(t, mark(&table, 3), Mark_Result.Marked)
	testing.expect_value(t, mark(&table, 3), Mark_Result.Already_Marked)
	for handle in 1 ..< u64(start_list.ROW_CAPACITY) {
		testing.expect_value(t, mark(&table, 100 + handle), Mark_Result.Marked)
	}
	full := table
	testing.expect_value(t, mark(&table, max(u64)), Mark_Result.Table_Full)
	testing.expect(t, table == full, "a full table changed")
	testing.expect(t, forget(&table, 3))
	testing.expect(t, !forget(&table, 3))
	testing.expect(t, !forget(&table, 0))
	testing.expect_value(t, mark(&table, max(u64)), Mark_Result.Marked)
	table = {}
	_, values := answer(&table, true, {4 = max(u64)})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
}

// A close that comes late, after another stop was asked or after the
// process stopped (a fault), marks nothing; and the close of the window of
// a terminal marks its writer only when the close asked the first stop of
// the terminal and the writer runs with no stop asked. The writer keeps the
// mark whatever ends it after: a console that stops itself when its
// terminal ends was closed.
@(test)
a_late_close_marks_nothing :: proc(t: ^testing.T) {
	for first_ask in First_Stop_Ask {
		for stopped in ([?]bool{false, true}) {
			testing.expectf(t, close_marks(first_ask, stopped) == (first_ask == .None && !stopped), "%v, stopped %v", first_ask, stopped)
		}
	}
	for terminal_first_ask in First_Stop_Ask {
		for writer_first_ask in First_Stop_Ask {
			for writer_stopped in ([?]bool{false, true}) {
				expected := terminal_first_ask == .Principal && writer_first_ask == .None && !writer_stopped
				testing.expect_value(t, writer_close_marks(terminal_first_ask, writer_first_ask, writer_stopped), expected)
			}
		}
	}
}

// The give of a handle number: a number that a mark holds, given again,
// reads Not_A_Principal; a second entry that holds the number loses it; a
// second give to one entry forgets the mark of the handle before; the
// start of a start policy leaves no mark and no number; a give of 0 or to
// an entry out of the slice changes nothing.
@(test)
a_handle_given_again_names_a_new_process :: proc(t: ^testing.T) {
	table: Table
	handles: [4]u64
	handle_take(&table, handles[:], 0, 5)
	testing.expect_value(t, mark(&table, handles[0]), Mark_Result.Marked)
	// The start policy closed 5 at a stop that it did not ask about; the
	// kernel gives 5 again for the process of the entry 1.
	handle_take(&table, handles[:], 1, 5)
	testing.expect_value(t, handles[0], 0)
	testing.expect_value(t, handles[1], 5)
	_, values := answer(&table, true, {4 = 5})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
	// A second give to the entry 1 forgets the mark of its handle before.
	testing.expect_value(t, mark(&table, handles[1]), Mark_Result.Marked)
	handle_take(&table, handles[:], 1, 6)
	testing.expect_value(t, handles[1], 6)
	_, values = answer(&table, true, {4 = 5})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
	// The edges: a handle 0, an entry before or past the slice.
	before := handles
	handle_take(&table, handles[:], 2, 0)
	handle_take(&table, handles[:], -1, 7)
	handle_take(&table, handles[:], len(handles), 7)
	testing.expect(t, handles == before, "an edge changed the handles")
	// The start of a start policy: no mark and no number stay.
	testing.expect_value(t, mark(&table, handles[1]), Mark_Result.Marked)
	launch(&table, handles[:])
	testing.expect(t, table == Table{} && handles == [4]u64{}, "a launch left a mark or a number")
	_, values = answer(&table, true, {4 = 6})
	testing.expect_value(t, values[0], u64(start_list.Stop_Asker.Not_A_Principal))
}

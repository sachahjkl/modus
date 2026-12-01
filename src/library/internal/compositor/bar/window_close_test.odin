#+build !freestanding
package bar

import "core:testing"
import "modus:display"

BOUND :: display.CLOSE_ANSWER_BOUND_MILLISECONDS

// A Close_Ready with no press, or with a value, is refused and counted, and
// makes no stop due.
@(test)
a_close_ready_with_no_press_or_a_value_stops_nothing :: proc(t: ^testing.T) {
	close: Window_Close
	cause, refused := close_ready(&close, {})
	testing.expect(t, refused && cause == .None)
	testing.expect(t, !close_stop_waits(&close))
	testing.expect(t, close_press(&close, 1000))
	for place in 0 ..< 7 {
		values: [7]u64
		values[place] = 1
		cause, refused = close_ready(&close, values)
		testing.expectf(t, refused && cause == .None, "a value at %v was taken", place)
	}
	testing.expect_value(t, close.answers_refused, 8)
	testing.expect(t, !close_stop_waits(&close))
	cause, refused = close_ready(&close, {})
	testing.expect(t, !refused && cause == .Answered)
	testing.expect(t, close_stop_waits(&close))
}

// A second press asks nothing and keeps the time of the first one: the bound
// counts from the first press.
@(test)
a_second_press_keeps_the_first_close :: proc(t: ^testing.T) {
	close: Window_Close
	testing.expect(t, close_press(&close, 1000))
	testing.expect(t, !close_press(&close, 3000))
	testing.expect_value(t, close.asked_at, 1000)
	time, due := close_wake(&close)
	testing.expect(t, due && time == 1000 + BOUND)
	// A clock that reads 0 still marks the press.
	zero: Window_Close
	testing.expect(t, close_press(&zero, 0))
	testing.expect(t, !close_press(&zero, 0))
}

// The bound: one millisecond before it nothing is due, at it and past it the
// stop is due once; a clock that went back is no bound.
@(test)
the_bound_makes_the_stop_due_once :: proc(t: ^testing.T) {
	close: Window_Close
	_ = close_press(&close, 1000)
	testing.expect_value(t, close_turn(&close, 999), Close_Stop_Cause.None)
	testing.expect_value(t, close_turn(&close, 1000 + BOUND - 1), Close_Stop_Cause.None)
	testing.expect_value(t, close_turn(&close, 1000 + BOUND), Close_Stop_Cause.Unanswered)
	testing.expect_value(t, close_turn(&close, 1000 + BOUND + 1), Close_Stop_Cause.None)
	_, due := close_wake(&close)
	testing.expect(t, !due, "a due stop has no bound to wake for")
	past: Window_Close
	_ = close_press(&past, 1000)
	testing.expect_value(t, close_turn(&past, 1000 + BOUND + 1), Close_Stop_Cause.Unanswered)
	// An answer after the bound changes nothing.
	cause, refused := close_ready(&close, {})
	testing.expect(t, !refused && cause == .None)
}

// An answer and the bound in one turn: the first one makes the stop due,
// the other one adds nothing, and the stop goes once.
@(test)
an_answer_and_the_bound_in_one_turn_send_one_stop :: proc(t: ^testing.T) {
	close: Window_Close
	_ = close_press(&close, 1000)
	cause, _ := close_ready(&close, {})
	testing.expect_value(t, cause, Close_Stop_Cause.Answered)
	testing.expect_value(t, close_turn(&close, 1000 + BOUND), Close_Stop_Cause.None)
	testing.expect(t, close_stop_waits(&close))
	close_stop_taken(&close)
	testing.expect(t, !close_stop_waits(&close))
	cause, _ = close_ready(&close, {})
	testing.expect_value(t, cause, Close_Stop_Cause.None)
	testing.expect(t, !close_stop_waits(&close))
}

// A full control ring keeps the stop waiting, with no time to wake for: the
// room of the ring wakes the loop, and the stop goes at the next take.
@(test)
a_full_control_ring_keeps_the_stop_waiting :: proc(t: ^testing.T) {
	close: Window_Close
	_ = close_press(&close, 1000)
	_ = close_turn(&close, 1000 + BOUND)
	for _ in 0 ..< 3 {
		testing.expect(t, close_stop_waits(&close), "the ring refused: the stop still waits")
		_, due := close_wake(&close)
		testing.expect(t, !due)
	}
	close_stop_taken(&close)
	testing.expect(t, !close_stop_waits(&close))
}

// Client_Remove clears the slot: the next window of the slot starts with no
// close, and its own press asks again.
@(test)
a_slot_after_client_remove_starts_with_no_close :: proc(t: ^testing.T) {
	close: Window_Close
	_ = close_press(&close, 1000)
	_, _ = close_ready(&close, {})
	close_stop_taken(&close)
	close = {}
	testing.expect_value(t, close_turn(&close, 1000 + BOUND), Close_Stop_Cause.None)
	_, due := close_wake(&close)
	testing.expect(t, !due)
	cause, refused := close_ready(&close, {})
	testing.expect(t, refused && cause == .None, "the answer of the window before is no answer of this one")
	testing.expect(t, close_press(&close, 2000))
}

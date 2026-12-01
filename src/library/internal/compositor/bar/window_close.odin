package bar

// The close of a window as a state machine with no ring and no clock
// (src/md/features/window_close.md): the compositor gives it the press, the
// answer Close_Ready, the time of a turn and the take of its stop by the
// control ring, and it says what to send. The zero value is a window with
// no close, so a slot that Client_Remove clears starts again from it.

import "modus:display"

Window_Close :: struct {
	asked_at:        u64, // The time of the system of the press, in milliseconds, or 0: no close.
	stop_due:        bool, // The answer or the bound came: the stop goes to the root service.
	stop_sent:       bool, // The control ring took the stop.
	answers_refused: u64, // The Close_Ready records with no press before them, or with a value.
}

// Why a stop of a close is due.
Close_Stop_Cause :: enum u8 {
	None       = 0, // No stop is due now.
	Answered   = 1, // The window answered Close_Ready.
	Unanswered = 2, // The bound passed with no answer.
}

// close_press takes a press of the close button at a time of the system.
// ask is true at the first press only: the compositor then sends
// Close_Asked. A clock that reads 0 still marks the press.
close_press :: proc "contextless" (close: ^Window_Close, now: u64) -> (ask: bool) {
	if close.asked_at != 0 {
		return false
	}
	close.asked_at = max(now, 1)
	return true
}

// close_ready takes a Close_Ready of the window. An answer with no press,
// or with a value, is refused and counted: it stops nothing. An answer
// after the stop is due changes nothing.
close_ready :: proc "contextless" (close: ^Window_Close, values: [7]u64) -> (cause: Close_Stop_Cause, refused: bool) {
	if close.asked_at == 0 || values != {} {
		close.answers_refused += 1
		return .None, true
	}
	if close.stop_due {
		return .None, false
	}
	close.stop_due = true
	return .Answered, false
}

// close_turn takes the time of a turn: the bound of a press with no answer
// makes the stop due. It gives the cause once, at the turn that makes it
// due.
close_turn :: proc "contextless" (close: ^Window_Close, now: u64) -> Close_Stop_Cause {
	if close.asked_at == 0 || close.stop_due {
		return .None
	}
	if now >= close.asked_at && now - close.asked_at >= display.CLOSE_ANSWER_BOUND_MILLISECONDS {
		close.stop_due = true
		return .Unanswered
	}
	return .None
}

// close_stop_waits says if a stop is due and the control ring has not taken
// it: the compositor sends it, and waits for room in the ring while it is
// full.
close_stop_waits :: proc "contextless" (close: ^Window_Close) -> bool {
	return close.stop_due && !close.stop_sent
}

// close_stop_taken records that the control ring took the stop: it never
// goes a second time.
close_stop_taken :: proc "contextless" (close: ^Window_Close) {
	close.stop_sent = true
}

// close_wake gives the time of the bound of a close that waits for its
// answer. A stop that waits for room in the control ring has no time: the
// room wakes the loop.
close_wake :: proc "contextless" (close: ^Window_Close) -> (time: u64, due: bool) {
	if close.asked_at == 0 || close.stop_due {
		return 0, false
	}
	return close.asked_at + display.CLOSE_ANSWER_BOUND_MILLISECONDS, true
}

package compositor

import "modus:contract/ring"
import "modus:contract/value_kinds"
import "modus:display"
import "modus:system"

// The close of a window (src/md/features/window_close.md): a press of the
// close button asks the process with Close_Asked; the stop goes to the root
// service at the answer Close_Ready, or at display.CLOSE_ANSWER_BOUND_MILLISECONDS
// after the press, whichever comes first. The stop stays the one stop that
// the principal asks of the root service, so the root service and the
// supervision of a start list read one cause for each close.

// window_close_ask starts the close of the window of a client. A second
// press while the close runs does nothing more: the stop comes at the
// answer or at the bound of the first press.
window_close_ask :: proc "contextless" (client: ^Client) {
	if client.ring_memory == 0 || client.close_asked_at != 0 {
		return
	}
	// The time of the system is never 0 after the start, so 0 stays "no
	// close"; max keeps it so on a clock that reads 0.
	client.close_asked_at = max(system.time(), 1)
	send(client, .Close_Asked, {})
	system.log_fact(.Info, Window_Close_Asked{window = window_field(client.title[:])})
}

// window_close_ready_take takes the answer Close_Ready of a window. An
// answer with no press before it is refused and counted: a process never
// stops itself through the compositor.
window_close_ready_take :: proc "contextless" (client: ^Client) {
	if client.close_asked_at == 0 {
		if client.close_answers_refused == 0 {
			system.log_fact(.Info, Window_Close_Answer_Refused{window = window_field(client.title[:])})
		}
		client.close_answers_refused += 1
		return
	}
	if client.close_stop_sent {
		return
	}
	window_close_stop_send(client)
	if client.close_stop_sent {
		system.log_fact(.Info, Window_Close_Answered{window = window_field(client.title[:])})
	}
}

// window_close_turn sends the stop of each window whose close passed the
// bound with no answer, and the stop that a full control ring did not
// take. The loop calls it once in each turn.
window_close_turn :: proc "contextless" (now: u64) {
	for &client in clients {
		if client.ring_memory == 0 || client.close_asked_at == 0 || client.close_stop_sent {
			continue
		}
		if client.close_stop_due {
			// The answer or the bound came, and the control ring was full.
			window_close_stop_send(&client)
			continue
		}
		if now >= client.close_asked_at && now - client.close_asked_at >= display.CLOSE_ANSWER_BOUND_MILLISECONDS {
			window_close_stop_send(&client)
			if client.close_stop_sent {
				system.log_fact(.Warning, Window_Close_Unanswered{bound = value_kinds.Time_In_Milliseconds(display.CLOSE_ANSWER_BOUND_MILLISECONDS), window = window_field(client.title[:])})
			}
		}
	}
}

// window_close_wake gives the nearest time at which window_close_turn has a
// stop to send: the bound of a close, or now for a stop that waits for room
// in the control ring. due is false when no close runs.
window_close_wake :: proc "contextless" () -> (time: u64, due: bool) {
	time = max(u64)
	for &client in clients {
		if client.ring_memory == 0 || client.close_asked_at == 0 || client.close_stop_sent {
			continue
		}
		due = true
		if client.close_stop_due {
			return 1, true // A time in the past: the stop is due now.
		}
		time = min(time, client.close_asked_at + display.CLOSE_ANSWER_BOUND_MILLISECONDS)
	}
	return
}

// window_close_stop_send asks the root service to stop the process of a
// client, once. A full control ring keeps it due, and the next turn sends
// it.
@(private = "file")
window_close_stop_send :: proc "contextless" (client: ^Client) {
	client.close_stop_due = true
	if system.send(&control.completions, ring.Record{kind = u32(display.Control.Stop), values = {0 = u64(client.ring_memory)}}) {
		client.close_stop_sent = true
	}
}

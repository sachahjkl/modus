package compositor

import "internal:compositor/bar"
import "modus:contract/ring"
import "modus:contract/value_kinds"
import "modus:display"
import "modus:system"

// The close of a window (src/md/features/window_close.md): a press of the
// close button asks the process with Close_Asked; the stop goes to the root
// service at the answer Close_Ready, or at display.CLOSE_ANSWER_BOUND_MILLISECONDS
// after the press, whichever comes first. The stop stays the one stop that
// the principal asks of the root service, so the root service and the
// supervision of a start list read one cause for each close. The decisions
// are the pure procedures of bar (window_close.odin there).

// window_close_ask starts the close of the window of a client. The window
// leaves the front, so the keys go to the next window and a pointer lock of
// it ends. A second press while the close runs does nothing more: the stop
// comes at the answer or at the bound of the first press.
window_close_ask :: proc "contextless" (client: ^Client) {
	if client.ring_memory == 0 || !bar.close_press(&client.close, system.time()) {
		return
	}
	index := int((uintptr(client) - uintptr(&clients[0])) / size_of(Client))
	for position in 0 ..< order_count {
		if order[position] == index {
			lower(position)
			break
		}
	}
	send(client, .Close_Asked, {})
	system.log_fact(.Info, Window_Close_Asked{window = window_field(client.title[:])})
}

// window_close_ready_take takes the answer Close_Ready of a window. An
// answer with no press before it, or with a value, is refused and counted
// (client_remove writes the count): a process never stops itself through
// the compositor.
window_close_ready_take :: proc "contextless" (client: ^Client, record: ring.Record) {
	cause, _ := bar.close_ready(&client.close, record.values)
	window_close_stop_cause_tell(client, cause)
}

// window_close_turn makes the stop of each close whose bound passed due, and
// sends each stop that waits. The loop calls it once in each turn, after the
// records of the windows, so an answer of this turn goes before its bound.
window_close_turn :: proc "contextless" (now: u64) {
	for &client in clients {
		if client.ring_memory == 0 {
			continue
		}
		window_close_stop_cause_tell(&client, bar.close_turn(&client.close, now))
		if bar.close_stop_waits(&client.close) && system.send(&control.completions, ring.Record{kind = u32(display.Control.Stop), tag = client.generation, values = {0 = u64(client.ring_memory)}}) {
			bar.close_stop_taken(&client.close)
		}
	}
}

// window_close_wait adds to the wait of the loop what a close waits for: the
// nearest bound, as a time, and the room of the control ring while a stop
// waits for it, so a full ring is no loop with no wait.
window_close_wait :: proc "contextless" (wait: ^system.Wait, deadline: u64) -> u64 {
	deadline := deadline
	room_waited := false
	for &client in clients {
		if client.ring_memory == 0 {
			continue
		}
		if time, due := bar.close_wake(&client.close); due {
			deadline = min(deadline, time)
		}
		if bar.close_stop_waits(&client.close) && !room_waited {
			system.wait_room(wait, &control.completions)
			room_waited = true
		}
	}
	return deadline
}

@(private = "file")
window_close_stop_cause_tell :: proc "contextless" (client: ^Client, cause: bar.Close_Stop_Cause) {
	switch cause {
	case .None:
	case .Answered:
		system.log_fact(.Info, Window_Close_Answered{window = window_field(client.title[:])})
	case .Unanswered:
		system.log_fact(.Warning, Window_Close_Unanswered{bound = value_kinds.Time_In_Milliseconds(display.CLOSE_ANSWER_BOUND_MILLISECONDS), window = window_field(client.title[:])})
	}
}

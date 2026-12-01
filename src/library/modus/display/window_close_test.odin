#+build !freestanding
#+build !modus
package display

import "modus:contract/ring"
import "modus:system"
import "core:testing"

// The close of a window (src/md/features/window_close.md): the event
// Close_Asked, and the one answer Close_Ready of the library.

@(private = "file")
close_window_of_test :: proc(ring_memory: []u8) -> Window {
	window: Window
	opened, ok := ring.open(raw_data(ring_memory), ring.PAGE_COUNT)
	assert(ok)
	window.ring = opened
	return window
}

// close_answers counts the Close_Ready records in the command ring, and
// empties it.
@(private = "file")
close_answers :: proc(window: ^Window) -> (answers: int) {
	for record in ring.pop(&window.ring.commands) {
		if record.kind == u32(Command.Close_Ready) && record.values == {} {
			answers += 1
		}
	}
	return
}

@(private = "file")
close_asked_push :: proc(window: ^Window) {
	assert(ring.push(&window.ring.completions, ring.Record{kind = u32(Event_Kind.Close_Asked)}))
}

// Close_Asked has no value: each word that is not 0, at each place, is
// refused, so a record of another contract is never a close.
@(test)
a_close_asked_with_a_value_is_refused :: proc(t: ^testing.T) {
	for place in 0 ..< 7 {
		for word in ([]u64{1, max(u64)}) {
			values: [7]u64
			values[place] = word
			event, ok := event_of_record({kind = u32(Event_Kind.Close_Asked), values = values})
			testing.expectf(t, !ok && event == {}, "Close_Asked with %v at %v was accepted", word, place)
		}
	}
	event, ok := event_of_record({kind = u32(Event_Kind.Close_Asked)})
	testing.expect(t, ok)
	testing.expect_value(t, event, Event{kind = .Close_Asked})
	// The word past the last event names no event.
	_, past_ok := event_of_record({kind = u32(max(Event_Kind)) + 1})
	testing.expect(t, !past_ok)
}

// The compositor reads Close_Ready as a command, and the word past it as
// none.
@(test)
the_word_of_close_ready_is_a_command :: proc(t: ^testing.T) {
	command, ok := command_of_ring_word(u32(Command.Close_Ready))
	testing.expect(t, ok && command == .Close_Ready)
	_, past_ok := command_of_ring_word(u32(max(Command)) + 1)
	testing.expect(t, !past_ok)
}

// A process that never said that it keeps changes answers at the event,
// once: a second Close_Asked and later events send no second answer.
@(test)
a_window_that_keeps_no_change_answers_the_close_at_once :: proc(t: ^testing.T) {
	ring_memory := make([]u8, ring.PAGE_COUNT * ring.PAGE_SIZE)
	defer delete(ring_memory)
	window := close_window_of_test(ring_memory)
	testing.expect(t, !window.close_asked)
	_, none := next_event(&window)
	testing.expect(t, !none)
	testing.expect_value(t, close_answers(&window), 0)
	close_asked_push(&window)
	event, ok := next_event(&window)
	testing.expect(t, ok && event.kind == .Close_Asked, "the process sees the close too")
	testing.expect(t, window.close_asked)
	testing.expect_value(t, close_answers(&window), 1)
	close_asked_push(&window)
	_, _ = next_event(&window)
	_, _ = next_event(&window)
	testing.expect_value(t, close_answers(&window), 0)
}

// A process that keeps changes answers through unkept_changes_set only:
// not at the event, not while a change is unkept, once at the first call
// with no unkept change, and never before the close.
@(test)
a_window_that_keeps_changes_answers_when_the_store_holds_them :: proc(t: ^testing.T) {
	ring_memory := make([]u8, ring.PAGE_COUNT * ring.PAGE_SIZE)
	defer delete(ring_memory)
	window := close_window_of_test(ring_memory)
	// No close: no answer, with or without unkept changes.
	unkept_changes_set(&window, false)
	unkept_changes_set(&window, true)
	testing.expect_value(t, close_answers(&window), 0)
	close_asked_push(&window)
	event, ok := next_event(&window)
	testing.expect(t, ok && event.kind == .Close_Asked)
	testing.expect_value(t, close_answers(&window), 0)
	unkept_changes_set(&window, true)
	_, _ = next_event(&window)
	testing.expect_value(t, close_answers(&window), 0)
	unkept_changes_set(&window, false)
	testing.expect_value(t, close_answers(&window), 1)
	unkept_changes_set(&window, false)
	unkept_changes_set(&window, true)
	unkept_changes_set(&window, false)
	testing.expect_value(t, close_answers(&window), 0)
}

// A change of the turn of the close, marked before the answer, holds the
// answer: a process that said "nothing unkept" in the turn before still
// answers only at its call of this turn.
@(test)
a_change_of_the_turn_of_the_close_holds_the_answer :: proc(t: ^testing.T) {
	ring_memory := make([]u8, ring.PAGE_COUNT * ring.PAGE_SIZE)
	defer delete(ring_memory)
	window := close_window_of_test(ring_memory)
	unkept_changes_set(&window, false)
	close_asked_push(&window)
	_, _ = next_event(&window)
	testing.expect_value(t, close_answers(&window), 0)
	// The release of a stroke of the same turn: the change waits.
	unkept_changes_set(&window, true)
	testing.expect_value(t, close_answers(&window), 0)
	unkept_changes_set(&window, false)
	testing.expect_value(t, close_answers(&window), 1)
}

// A held answer adds the room of the command ring to the wait of the window,
// so the wait ends when the compositor reads the ring; a window with no close,
// with its answer sent, or with an unkept change adds nothing.
@(test)
a_held_answer_waits_for_room_in_the_command_ring :: proc(t: ^testing.T) {
	ring_memory := make([]u8, ring.PAGE_COUNT * ring.PAGE_SIZE)
	defer delete(ring_memory)
	window := close_window_of_test(ring_memory)
	words_of_wait :: proc(window: ^Window) -> int {
		list: system.Wait
		wait_events(&list, window)
		return list.count
	}
	plain := words_of_wait(&window)
	unkept_changes_set(&window, true)
	close_asked_push(&window)
	_, _ = next_event(&window)
	testing.expect_value(t, words_of_wait(&window), plain)
	for ring.push(&window.ring.commands, ring.Record{kind = u32(Command.Picture_Due)}) {}
	unkept_changes_set(&window, false)
	testing.expect(t, !window.close_answered)
	testing.expect_value(t, words_of_wait(&window), plain + 1)
	_ = close_answers(&window)
	unkept_changes_set(&window, false)
	testing.expect(t, window.close_answered)
	testing.expect_value(t, words_of_wait(&window), plain)
}

// A full command ring keeps the answer due: no answer is lost, and none is
// sent twice.
@(test)
a_full_ring_keeps_the_answer_of_the_close_due :: proc(t: ^testing.T) {
	for keeps_changes in ([]bool{false, true}) {
		ring_memory := make([]u8, ring.PAGE_COUNT * ring.PAGE_SIZE)
		defer delete(ring_memory)
		window := close_window_of_test(ring_memory)
		if keeps_changes {
			unkept_changes_set(&window, true)
		}
		for ring.push(&window.ring.commands, ring.Record{kind = u32(Command.Picture_Due)}) {}
		close_asked_push(&window)
		_, _ = next_event(&window)
		if keeps_changes {
			unkept_changes_set(&window, false)
		}
		testing.expect(t, !window.close_answered, "a full ring took no answer")
		testing.expect_value(t, close_answers(&window), 0)
		// The ring has room again: the next call sends the answer once.
		if keeps_changes {
			unkept_changes_set(&window, false)
		} else {
			_, _ = next_event(&window)
		}
		testing.expect_value(t, close_answers(&window), 1)
		_, _ = next_event(&window)
		unkept_changes_set(&window, false)
		testing.expect_value(t, close_answers(&window), 0)
	}
}

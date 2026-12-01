#+build !freestanding
package debugger_window

import "base:intrinsics"
import "core:testing"
import "modus:system"

// The test runs on the host: the module links src/library/modus/system,
// whose call of an export is an entry of the machine that the host does
// not have. No test here calls an export; a call stops the test.
@(export, link_name = "export_call")
host_export_call :: proc "c" (address: uintptr, integers, floats, results: rawptr) {intrinsics.trap()}

@(private = "file")
queue_empty :: proc() {
	act_queue_count, window_note_count = 0, 0
}

// An empty queue gives no act. The queue keeps the order of the acts and
// the text of each one, up to its capacity. One act past it does not
// enter: the queue does not change, and the note of the window names the
// act that did not run. After one take, an act enters again, at the end.
@(test)
act_queue_refuses_one_past_its_capacity_and_keeps_the_order :: proc(t: ^testing.T) {
	queue_empty()
	defer queue_empty()
	_, taken := act_queue_take()
	testing.expect(t, !taken)
	for index in 0 ..< ACT_QUEUE_CAPACITY {
		act_queue_add(.Remove_Breakpoint, index, "place")
	}
	testing.expect_value(t, act_queue_count, ACT_QUEUE_CAPACITY)
	testing.expect_value(t, window_note_count, 0)
	act_queue_add(.Detach)
	testing.expect_value(t, act_queue_count, ACT_QUEUE_CAPACITY)
	testing.expect_value(t, string(window_note[:window_note_count]), "the window holds 8 acts that wait for the service debugger already: the detach did not run")
	for slot in act_queue[:act_queue_count] {
		testing.expect_value(t, slot.act, Window_Act.Remove_Breakpoint)
	}
	first, has_first := act_queue_take()
	testing.expect(t, has_first)
	testing.expect_value(t, first.index, 0)
	testing.expect_value(t, string(first.text[:first.text_count]), "place")
	act_queue_add(.Hold)
	testing.expect_value(t, act_queue_count, ACT_QUEUE_CAPACITY)
	for expected in 1 ..< ACT_QUEUE_CAPACITY {
		act, has := act_queue_take()
		testing.expect(t, has)
		testing.expect_value(t, act.index, expected)
	}
	last, has_last := act_queue_take()
	testing.expect(t, has_last)
	testing.expect_value(t, last.act, Window_Act.Hold)
	_, taken = act_queue_take()
	testing.expect(t, !taken)
}

// A text longer than a debug place is cut to the bytes of the place: the
// service refuses a longer place anyway, and the queue never writes past
// its slot.
@(test)
act_queue_cuts_a_text_at_the_bytes_of_a_place :: proc(t: ^testing.T) {
	queue_empty()
	defer queue_empty()
	long: [PLACE_LIMIT + 1]u8
	for &byte in long {
		byte = 'a'
	}
	act_queue_add(.Break_At_Place, 0, string(long[:]))
	act, _ := act_queue_take()
	testing.expect_value(t, act.text_count, PLACE_LIMIT)
	act_queue_add(.Break_At_Place, 0, "")
	act, _ = act_queue_take()
	testing.expect_value(t, act.text_count, 0)
}

// The wake of the loop. Idle: the next read again, and a read that is due
// now wakes now, never in the past. A job under one period: the time when
// it shows as a wait, at the edge one millisecond before it too. A job at
// that time or past it, and a window whose worker did not start: no timed
// wake, so the loop sleeps until an event; a wake in the past would spin.
@(test)
loop_wake_never_gives_a_time_that_passed :: proc(t: ^testing.T) {
	testing.expect_value(t, loop_wake(1000, true, false, 0, 1500), u64(1500))
	testing.expect_value(t, loop_wake(1000, true, false, 0, 1000), u64(1000))
	testing.expect_value(t, loop_wake(1000, true, false, 0, 0), u64(1000))
	testing.expect_value(t, loop_wake(1000, true, true, 800, 0), u64(800 + REFRESH_MILLISECONDS))
	testing.expect_value(t, loop_wake(800 + REFRESH_MILLISECONDS - 1, true, true, 800, 0), u64(800 + REFRESH_MILLISECONDS))
	testing.expect_value(t, loop_wake(800 + REFRESH_MILLISECONDS, true, true, 800, 0), system.WAIT_FOREVER)
	testing.expect_value(t, loop_wake(60_000, true, true, 800, 0), system.WAIT_FOREVER)
	testing.expect_value(t, loop_wake(1000, false, false, 0, 0), system.WAIT_FOREVER)
	testing.expect_value(t, loop_wake(1000, false, true, 800, 0), system.WAIT_FOREVER)
}

// The length of a watch: a last word 1, 2, 4 or 8 after a space. Each
// other last word, a word with no space before it, and a text of one or
// two bytes keep the whole text as the place and 8 bytes.
@(test)
watch_place_and_length_takes_only_a_length_of_the_hardware :: proc(t: ^testing.T) {
	cases := [?]struct {
		text:   string,
		place:  string,
		length: i64,
	} {
		{"", "", WATCH_LENGTH},
		{"4", "4", WATCH_LENGTH},
		{" 4", " 4", WATCH_LENGTH},
		{"a 3", "a 3", WATCH_LENGTH},
		{"a 0", "a 0", WATCH_LENGTH},
		{"a 16", "a 16", WATCH_LENGTH},
		{"rounds4", "rounds4", WATCH_LENGTH},
		{"a 1", "a", 1},
		{"debug_target::shape.phase 4", "debug_target::shape.phase", 4},
		{"0x403010  8", "0x403010", 8},
	}
	for item in cases {
		place, length := watch_place_and_length(item.text)
		testing.expectf(t, place == item.place && length == item.length, "%q gives %q and %d", item.text, place, length)
	}
}

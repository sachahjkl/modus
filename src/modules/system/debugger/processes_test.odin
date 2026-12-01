#+build !freestanding
package debugger

import "base:intrinsics"
import "core:testing"
import "modus:system"

// The test runs on the host: the module links src/library/modus/system,
// whose call of an export is an entry of the machine that the host does
// not have. No test here calls an export; a call stops the test.
@(export, link_name = "export_call")
host_export_call :: proc "c" (address: uintptr, integers, floats, results: rawptr) {intrinsics.trap()}

// A completion of Debuggable comes from the root service. A name of zeros
// ends the list, whatever the place says. A place equal to the place sent,
// one before it, 0 and one that wrapped do not move forward: the list
// refuses them, so its loop always ends. One past the place, and the
// largest place, move forward, last.
@(test)
debuggable_answer_read_refuses_a_place_that_does_not_move_forward :: proc(t: ^testing.T) {
	packed := system.name_pack("debug_target")
	with_name :: proc(packed: [4]u64, next: u64) -> [7]u64 {
		return {packed[0], packed[1], packed[2], packed[3], next, 0, 0}
	}
	_, next, read := debuggable_answer_read({4 = 9}, 5)
	testing.expect_value(t, read, Debuggable_Answer.End)
	testing.expect_value(t, next, u64(5))
	for answered in ([?]u64{5, 4, 0}) {
		_, _, refused := debuggable_answer_read(with_name(packed, answered), 5)
		testing.expectf(t, refused == .Place_Not_Forward, "the place %d after 5 is taken", answered)
	}
	_, _, at_the_largest := debuggable_answer_read(with_name(packed, 0), max(u64))
	testing.expect_value(t, at_the_largest, Debuggable_Answer.Place_Not_Forward)
	for answered in ([?]u64{6, max(u64)}) {
		name, moved, taken := debuggable_answer_read(with_name(packed, answered), 5)
		testing.expect_value(t, taken, Debuggable_Answer.Name)
		testing.expect_value(t, moved, answered)
		testing.expect_value(t, system.name_of(name[:]), "debug_target")
	}
}

// A name that the list holds is found, a name that it does not hold and
// the empty list find none.
@(test)
process_row_holds_finds_only_a_listed_name :: proc(t: ^testing.T) {
	rows: [2]Process_Row
	system.format(rows[0].process[:], "clock")
	system.format(rows[1].process[:], "debug_target")
	testing.expect(t, !process_row_holds(rows[:0], "clock"))
	testing.expect(t, process_row_holds(rows[:], "debug_target"))
	testing.expect(t, !process_row_holds(rows[:], "debug"))
	testing.expect(t, !process_row_holds(rows[:], "debug_target_two"))
}

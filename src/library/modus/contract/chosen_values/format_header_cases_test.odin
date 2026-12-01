#+build !freestanding
#+build !modus
package chosen_values

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_chosen_values_refuse_each_header_case :: proc(t: ^testing.T) {
	buffer: [512]u8
	written, problem := write_record({}, {{name = "font", kind = .Choose, value = 1}}, buffer[:])
	testing.expect_value(t, problem, Record_Problem.None)
	good := buffer[:written]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Chosen_Values, header_case)
		_, read_problem := read_record(changed)
		refused := read_problem != .None
		testing.expectf(t, refused, "Chosen_Values, %v: taken", header_case)
	}
	_, good_problem := read_record(good)
	testing.expect_value(t, good_problem, Record_Problem.None)
}

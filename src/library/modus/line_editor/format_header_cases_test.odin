#+build !freestanding
#+build !modus
package line_editor

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_line_history_refuses_each_header_case :: proc(t: ^testing.T) {
	history := new(History)
	defer free(history)
	read_back := new(History)
	defer free(read_back)
	history_add(history, "help()")
	buffer: [HISTORY_FILE_SIZE_LIMIT]u8
	good := history_file_write(history, buffer[:])
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Line_History, header_case)
		history_add(read_back, "left from before")
		refused := history_file_read(changed, read_back) != .None && history_count(read_back) == 0
		testing.expectf(t, refused, "Line_History, %v: taken", header_case)
	}
	testing.expect_value(t, history_file_read(good, read_back), History_File_Problem.None)
}

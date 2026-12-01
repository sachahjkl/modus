#+build !freestanding
#+build !modus
package interface_messages

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_interface_language_pack_refuses_each_header_case :: proc(t: ^testing.T) {
	buffer: [4096]u8
	written, status := pack_encode("en", nil, buffer[:])
	testing.expect_value(t, status, Pack_Status.Ok)
	good := buffer[:written]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Interface_Language_Pack, header_case)
		_, read_status := pack_read_header(changed)
		refused := read_status != .Ok
		testing.expectf(t, refused, "Interface_Language_Pack, %v: taken", header_case)
	}
	_, good_status := pack_read_header(good)
	testing.expect_value(t, good_status, Pack_Status.Ok)
}

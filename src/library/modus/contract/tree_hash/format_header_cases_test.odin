#+build !freestanding
#+build !modus
package tree_hash

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_content_tree_refuses_each_header_case :: proc(t: ^testing.T) {
	buffer: [256]u8
	written, refusal := tree_encode(nil, buffer[:])
	testing.expect_value(t, refusal, Tree_Refusal.None)
	good := buffer[:written]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Content_Tree, header_case)
		_, validate_refusal := tree_validate(changed)
		refused := validate_refusal != .None
		testing.expectf(t, refused, "Content_Tree, %v: taken", header_case)
	}
	_, good_refusal := tree_validate(good)
	testing.expect_value(t, good_refusal, Tree_Refusal.None)
}

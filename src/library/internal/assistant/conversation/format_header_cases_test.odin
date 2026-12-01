#+build !freestanding
#+build !modus
package conversation

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_conversation_refuses_each_header_case :: proc(t: ^testing.T) {
	source := new(Conversation)
	defer free(source)
	destination := new(Conversation)
	defer free(destination)
	good := make([]u8, persist_encoded_size(source), context.temp_allocator)
	written, refusal := persist_encode(source, good)
	testing.expect_value(t, refusal, Persist_Refusal.None)
	good = good[:written]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Assistant_Conversation, header_case)
		refused := persist_decode(destination, changed) != .None
		testing.expectf(t, refused, "Assistant_Conversation, %v: taken", header_case)
	}
	testing.expect_value(t, persist_decode(destination, good), Persist_Refusal.None)
}

#+build !freestanding
#+build !modus
package storage

import "modus:contract/storage_status"
import "core:testing"
import block "modus:contract/block"
import "modus:system"

// The kind of a Listed row comes from the storage service. Each word that
// names no entry is refused first: None, one past the last kind, a
// negative word, the largest and the smallest word. Then each kind of an
// entry comes back from its own word.
@(test)
a_kind_that_names_no_entry_is_refused :: proc(t: ^testing.T) {
	refused := [?]i64{i64(Entry_Kind.None), i64(max(Entry_Kind)) + 1, -1, max(i64), min(i64)}
	for word in refused {
		_, ok := entry_kind_of_word(word)
		testing.expectf(t, !ok, "the kind %d names no entry, and it is taken", word)
	}
	for kind in Entry_Kind {
		if kind == .None {
			continue
		}
		read, ok := entry_kind_of_word(i64(kind))
		testing.expect(t, ok)
		testing.expect_value(t, read, kind)
	}
}

// The bound of a call: past the bound of the disk, so that a silent disk
// answers Device before the client gives up; never in the past, at the
// largest time too.
@(test)
the_bound_of_a_call_passes_the_bound_of_the_disk :: proc(t: ^testing.T) {
	testing.expect(t, storage_status.ANSWER_BOUND_MILLISECONDS > block.NO_ANSWER_BOUND_MILLISECONDS)
	testing.expect_value(t, call_deadline(0), u64(storage_status.ANSWER_BOUND_MILLISECONDS))
	testing.expect_value(t, call_deadline(5), u64(5 + storage_status.ANSWER_BOUND_MILLISECONDS))
	edge := system.WAIT_FOREVER - storage_status.ANSWER_BOUND_MILLISECONDS
	testing.expect_value(t, call_deadline(edge), system.WAIT_FOREVER)
	testing.expect_value(t, call_deadline(edge + 1), system.WAIT_FOREVER)
	testing.expect_value(t, call_deadline(max(u64)), system.WAIT_FOREVER)
}

// After No_Answer the client waits for the answer of the late call only:
// an answer of another tag, a tag 0, or a second look after the answer came
// does not clear it, and the client serves again once it came.
@(test)
a_late_answer_clears_the_late_call_once :: proc(t: ^testing.T) {
	client: Client
	testing.expect(t, !late_answer_is(&client, 0))
	testing.expect(t, !late_answer_is(&client, 7))
	client.late_tag = 7
	testing.expect(t, !late_answer_is(&client, 0))
	testing.expect(t, !late_answer_is(&client, 6))
	testing.expect(t, !late_answer_is(&client, 8))
	testing.expect_value(t, client.late_tag, u32(7))
	testing.expect(t, late_answer_is(&client, 7))
	testing.expect_value(t, client.late_tag, u32(0))
	testing.expect(t, !late_answer_is(&client, 7))
	testing.expect(t, !client.gone)
}

// Handle words returned by map_object are validated at the border: zero,
// negative values, and values past u32 are refused; valid handle numbers pass.
@(test)
map_object_handle_border_refuses_out_of_range_words :: proc(t: ^testing.T) {
	refused := [?]i64{min(i64), -1, 0, i64(max(u32)) + 1, max(i64)}
	for word in refused {
		h, ok := map_object_handle_of_word(word)
		testing.expectf(t, !ok && h == 0, "word %d must be refused as a handle", word)
	}
	for word in ([?]i64{1, 42, i64(max(u32))}) {
		h, ok := map_object_handle_of_word(word)
		testing.expectf(t, ok && h == system.Handle(word), "word %d must map to its handle", word)
	}
}

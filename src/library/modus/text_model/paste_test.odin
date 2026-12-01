#+build !freestanding
#+build !modus
package text_model

import "core:testing"

@(private = "file")
text_with :: proc(bytes: string) -> ^Text {
	text := new(Text)
	if len(bytes) > 0 {
		problem := text_insert(text, transmute([]u8)bytes)
		assert(problem == .None)
	}
	return text
}

// Paste_Source is a paste for the tests: the bytes that a reader gives,
// with the count that it says.
@(private = "file")
Paste_Source :: struct {
	bytes: string,
	count: int,
}

@(private = "file")
read_source :: proc "contextless" (user_data: rawptr, room: []u8) -> int {
	source := (^Paste_Source)(user_data)
	copy(room, source.bytes)
	return source.count
}

@(private = "file")
paste :: proc(text: ^Text, bytes: string) -> Edit_Problem {
	source := Paste_Source{bytes, len(bytes)}
	return text_paste(text, len(bytes), read_source, &source)
}

@(test)
a_paste_of_no_byte_or_less_is_refused_and_changes_nothing :: proc(t: ^testing.T) {
	text := text_with("abcd")
	defer free(text)
	selection_set(text, 1, 3)
	source := Paste_Source{"xy", 2}
	for wanted in ([?]int{0, -1, min(int)}) {
		testing.expect_value(t, text_paste(text, wanted, read_source, &source), Edit_Problem.Empty)
	}
	testing.expect_value(t, text_paste(text, 2, nil, &source), Edit_Problem.Empty)
	// The reader refuses: it gives no byte, or less than none.
	for count in ([?]int{0, -1, min(int)}) {
		refused := Paste_Source{"xy", count}
		testing.expect_value(t, text_paste(text, 2, read_source, &refused), Edit_Problem.Empty)
	}
	testing.expect_value(t, text.anchor, 1)
	testing.expect_value(t, text.caret, 3)
	testing.expect_value(t, string(text_bytes(text)), "abcd")
}

@(test)
a_paste_past_the_capacity_or_past_its_room_is_refused_and_the_bound_is_taken :: proc(t: ^testing.T) {
	text := text_with("ab")
	defer free(text)
	selection_set(text, 0, 1)
	free_bytes := TEXT_CAPACITY - 2
	source := Paste_Source{"x", 1}
	for wanted in ([?]int{free_bytes + 1, max(int)}) {
		testing.expect_value(t, text_paste(text, wanted, read_source, &source), Edit_Problem.Too_Long)
	}
	// A reader that says more than its room.
	for count in ([?]int{2, max(int)}) {
		lying := Paste_Source{"x", count}
		testing.expect_value(t, text_paste(text, 1, read_source, &lying), Edit_Problem.Too_Long)
	}
	testing.expect_value(t, text_length(text), 2)
	testing.expect_value(t, text.anchor, 0)
	testing.expect_value(t, text.caret, 1)
	testing.expect_value(t, string(text_bytes(text)), "ab")
	// The bound itself: the room holds the paste while the selection is
	// still in the text.
	full := Paste_Source{count = free_bytes}
	fill :: proc "contextless" (user_data: rawptr, room: []u8) -> int {
		for index in 0 ..< len(room) {
			room[index] = 'x'
		}
		return (^Paste_Source)(user_data).count
	}
	testing.expect_value(t, text_paste(text, free_bytes, fill, &full), Edit_Problem.None)
	testing.expect_value(t, text_length(text), free_bytes + 1)
	testing.expect_value(t, byte_at(text, free_bytes), 'b')
	testing.expect_value(t, text.caret, free_bytes)
}

@(test)
a_commit_that_is_not_text_is_refused_and_keeps_the_text_and_the_selection :: proc(t: ^testing.T) {
	refused := [?]string {
		"\r", // A carriage return: a control character.
		"a\x00b", // A control character inside.
		"\xff", // No UTF-8.
		"\xc3", // A sequence cut short.
		"\xc0\xaf", // An overlong form.
		"\xed\xa0\x80", // A surrogate.
		"\xc2\x85", // U+0085, a control character in two bytes.
	}
	for bytes in refused {
		text := text_with("abcd")
		selection_set(text, 3, 1)
		testing.expect_value(t, paste(text, bytes), Edit_Problem.Not_Text)
		testing.expect_value(t, text.anchor, 3)
		testing.expect_value(t, text.caret, 1)
		testing.expect_value(t, string(text_bytes(text)), "abcd")
		free(text)
	}
}

@(test)
a_paste_shorter_than_its_room_takes_only_its_bytes :: proc(t: ^testing.T) {
	text := text_with("abcd")
	defer free(text)
	selection_set(text, 1, 2)
	source := Paste_Source{"xyz", 2}
	testing.expect_value(t, text_paste(text, 8, read_source, &source), Edit_Problem.None)
	testing.expect_value(t, string(text_bytes(text)), "axycd")
	testing.expect_value(t, text.caret, 3)
}

@(test)
a_paste_replaces_the_selection_whatever_its_length_and_side :: proc(t: ^testing.T) {
	Case :: struct {
		before:        string,
		anchor, caret: int,
		pasted:        string,
		after:         string,
		caret_after:   int,
	}
	cases := [?]Case {
		{"abcd", 1, 3, "XYZ", "aXYZd", 4}, // Longer than the selection.
		{"abcd", 3, 1, "X", "aXd", 2}, // Shorter, the caret before the anchor.
		{"abcd", 0, 4, "é", "é", 2}, // The whole text, by a character of two bytes.
		{"abcd", 2, 2, "one\n\ttwo", "abone\n\ttwocd", 10}, // No selection: an insert, line end and tab kept.
		{"", 0, 0, "x", "x", 1}, // An empty text.
		{"abcd", 4, 4, "€", "abcd€", 7}, // At the end.
	}
	for item in cases {
		text := text_with(item.before)
		// The gap at the start: the paste moves it.
		selection_set(text, 0, 0)
		testing.expect_value(t, text_insert(text, transmute([]u8)string("_")), Edit_Problem.None)
		testing.expect(t, text_delete_before(text))
		selection_set(text, item.anchor, item.caret)
		testing.expect_value(t, paste(text, item.pasted), Edit_Problem.None)
		testing.expect_value(t, text.caret, item.caret_after)
		testing.expect_value(t, text.anchor, item.caret_after)
		testing.expect_value(t, string(text_bytes(text)), item.after)
		free(text)
	}
}

@(test)
the_selected_bytes_are_one_slice_across_the_gap :: proc(t: ^testing.T) {
	text := text_with("one two")
	defer free(text)
	selection_set(text, 3, 3)
	testing.expect_value(t, len(selection_bytes(text)), 0)
	// The gap in the middle of the selection.
	selection_set(text, 2, 2)
	testing.expect_value(t, text_insert(text, transmute([]u8)string("-")), Edit_Problem.None)
	selection_set(text, 1, 6)
	testing.expect_value(t, string(selection_bytes(text)), "n-e t")
	selection_set(text, 8, 0)
	testing.expect_value(t, string(selection_bytes(text)), "on-e two")
}

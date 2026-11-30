#+build !freestanding
#+build !modus
package text_model

import "core:testing"

@(private = "file")
text_of :: proc(bytes: string) -> ^Text {
	text := new(Text)
	if len(bytes) > 0 {
		problem := text_insert(text, transmute([]u8)bytes)
		assert(problem == .None)
	}
	return text
}

// text_in_room makes a text in a buffer of a fixed size, with no growth:
// a command that needs more room must be refused whole.
@(private = "file")
text_in_room :: proc(bytes: string, room: []u8) -> ^Text {
	text := new(Text)
	text_init_buffer(text, room)
	if len(bytes) > 0 {
		problem := text_insert(text, transmute([]u8)bytes)
		assert(problem == .None)
	}
	return text
}

@(private = "file")
as_string :: proc(text: ^Text) -> string {
	return string(text_bytes(text))
}

@(test)
moves_by_word_stop_at_the_edges_and_at_line_ends :: proc(t: ^testing.T) {
	empty := text_of("")
	defer free(empty)
	testing.expect_value(t, word_end_after(empty, 0), 0)
	testing.expect_value(t, word_start_before(empty, 0), 0)
	// Places out of the text are clamped, never read past it.
	testing.expect_value(t, word_end_after(empty, 99), 0)
	testing.expect_value(t, word_start_before(empty, -5), 0)

	text := text_of("foo.bar  baz\n\tété_1")
	defer free(text)
	testing.expect_value(t, word_end_after(text, 0), 3) // "foo"
	testing.expect_value(t, word_end_after(text, 3), 4) // "."
	testing.expect_value(t, word_end_after(text, 4), 7) // "bar"
	testing.expect_value(t, word_end_after(text, 7), 12) // the spaces, then "baz"
	testing.expect_value(t, word_end_after(text, 12), 13) // the line end: the next line
	// A character past ASCII is part of a word: "été_1" is one run.
	length := text_length(text)
	testing.expect_value(t, word_end_after(text, 13), length)
	testing.expect_value(t, word_end_after(text, length), length)
	testing.expect_value(t, word_start_before(text, length), 14)
	testing.expect_value(t, word_start_before(text, 14), 13) // the tab: a run of spaces stops at the line end
	testing.expect_value(t, word_start_before(text, 13), 12)
	testing.expect_value(t, word_start_before(text, 12), 9)
	testing.expect_value(t, word_start_before(text, 9), 4)
	testing.expect_value(t, word_start_before(text, 1), 0)

	// The motions use them, and Shift keeps the anchor.
	layout := new(Layout)
	defer free(layout)
	layout_init_buffer(layout, nil)
	layout_compute(layout, text, 80, .Character)
	selection_set(text, 0, 0)
	caret_move(text, layout, .Word_Right, true, 1)
	testing.expect_value(t, text.anchor, 0)
	testing.expect_value(t, text.caret, 3)
	caret_move(text, layout, .Word_Left, false, 1)
	testing.expect_value(t, text.caret, 0)
	testing.expect_value(t, text.anchor, 0)
}

@(test)
a_double_press_takes_one_run_and_a_triple_press_one_line :: proc(t: ^testing.T) {
	empty := text_of("")
	defer free(empty)
	first, last := word_range_at(empty, 0)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, last, 0)
	first, last = line_range_at(empty, 0)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, last, 0)

	text := text_of("ab  cd\n\nxé")
	defer free(text)
	first, last = word_range_at(text, 1)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, last, 2)
	first, last = word_range_at(text, 3) // the spaces are a run of their own
	testing.expect_value(t, first, 2)
	testing.expect_value(t, last, 4)
	first, last = word_range_at(text, 6) // the end of a line: the word before
	testing.expect_value(t, first, 4)
	testing.expect_value(t, last, 6)
	first, last = word_range_at(text, 7) // an empty line
	testing.expect_value(t, first, 7)
	testing.expect_value(t, last, 7)
	// The end of the text, and a place inside a character, give "xé" whole.
	first, last = word_range_at(text, text_length(text))
	testing.expect_value(t, first, 8)
	testing.expect_value(t, last, text_length(text))
	first, last = word_range_at(text, text_length(text) - 1)
	testing.expect_value(t, first, 8)
	testing.expect_value(t, last, text_length(text))

	first, last = line_range_at(text, 2)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, last, 7) // with its line end
	first, last = line_range_at(text, 9)
	testing.expect_value(t, first, 8)
	testing.expect_value(t, last, text_length(text)) // the last line has none
}

@(test)
word_deletes_remove_nothing_at_the_edges :: proc(t: ^testing.T) {
	text := text_of("one two")
	defer free(text)
	selection_set(text, 0, 0)
	testing.expect(t, !text_delete_word_before(text))
	selection_set(text, 7, 7)
	testing.expect(t, !text_delete_word_after(text))
	testing.expect_value(t, as_string(text), "one two")
	testing.expect(t, text_delete_word_before(text))
	testing.expect_value(t, as_string(text), "one ")
	selection_set(text, 0, 0)
	testing.expect(t, text_delete_word_after(text))
	testing.expect_value(t, as_string(text), " ")
	// A selection goes first, whatever the word.
	text_select_all(text)
	testing.expect(t, text_delete_word_after(text))
	testing.expect_value(t, as_string(text), "")
}

@(test)
enter_keeps_the_indentation_and_refuses_an_unknown_unit :: proc(t: ^testing.T) {
	text := text_of("\tif x {")
	defer free(text)
	testing.expect_value(t, text_insert_line_end_with_indent(text, {unit = Indent_Unit(7)}), Edit_Problem.Not_Text)
	testing.expect_value(t, as_string(text), "\tif x {")
	testing.expect_value(t, text_insert_line_end_with_indent(text, {unit = .Tab, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "\tif x {\n\t\t")
	testing.expect_value(t, text.caret, text_length(text))
	// With no bracket rule, only the indentation of the line.
	testing.expect_value(t, text_insert_line_end_with_indent(text, {unit = .Tab}), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "\tif x {\n\t\t\n\t\t")

	// The caret inside the indentation keeps only the part before it.
	inside := text_of("    word")
	defer free(inside)
	selection_set(inside, 2, 2)
	testing.expect_value(t, text_insert_line_end_with_indent(inside, {unit = .Four_Spaces}), Edit_Problem.None)
	testing.expect_value(t, as_string(inside), "  \n    word")
	testing.expect_value(t, inside.caret, 5)

	// A selection is replaced; at the start of an empty text, one line end.
	selection_set(inside, 0, text_length(inside))
	testing.expect_value(t, text_insert_line_end_with_indent(inside, {unit = .Tab}), Edit_Problem.None)
	testing.expect_value(t, as_string(inside), "\n")
}

@(test)
enter_with_no_room_changes_nothing :: proc(t: ^testing.T) {
	room: [4]u8
	text := text_in_room("\t\tx", room[:])
	defer free(text)
	// A line end and two tabs: 6 bytes in a room of 4.
	testing.expect_value(t, text_insert_line_end_with_indent(text, {unit = .Tab}), Edit_Problem.Too_Long)
	testing.expect_value(t, as_string(text), "\t\tx")
	testing.expect_value(t, text.caret, 3)
}

@(test)
tab_indents_and_shift_tab_outdents_the_selected_lines :: proc(t: ^testing.T) {
	text := text_of("a\nb\nc\n")
	defer free(text)
	// A selection that ends at the start of the line "c" does not take it.
	selection_set(text, 0, 4)
	testing.expect(t, selection_spans_lines(text))
	testing.expect_value(t, lines_indent(text, Indent_Unit(9)), Edit_Problem.Not_Text)
	testing.expect_value(t, lines_indent(text, .Tab), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "\ta\n\tb\nc\n")
	testing.expect_value(t, text.anchor, 1)
	testing.expect_value(t, text.caret, 6)
	testing.expect(t, lines_outdent(text, .Tab))
	testing.expect_value(t, as_string(text), "a\nb\nc\n")
	testing.expect_value(t, text.anchor, 0)
	testing.expect_value(t, text.caret, 4)
	// Nothing to remove: false, and nothing changed.
	testing.expect(t, !lines_outdent(text, .Tab))
	testing.expect(t, !lines_outdent(text, Indent_Unit(9)))
	testing.expect_value(t, as_string(text), "a\nb\nc\n")

	// Spaces: at most one unit, fewer when the line has fewer; a caret
	// inside the removed spaces goes to the start of the line.
	spaces := text_of("     x\n y")
	defer free(spaces)
	selection_set(spaces, 3, text_length(spaces))
	testing.expect(t, lines_outdent(spaces, .Four_Spaces))
	testing.expect_value(t, as_string(spaces), " x\ny")
	testing.expect_value(t, spaces.anchor, 0)
	testing.expect_value(t, spaces.caret, text_length(spaces))

	// One line, the caret alone: Shift+Tab outdents its line.
	single := text_of("\t\tz")
	defer free(single)
	selection_set(single, 3, 3)
	testing.expect(t, !selection_spans_lines(single))
	testing.expect(t, lines_outdent(single, .Tab))
	testing.expect_value(t, as_string(single), "\tz")
	testing.expect_value(t, single.caret, 2)
}

@(test)
indent_with_no_room_changes_nothing :: proc(t: ^testing.T) {
	room: [5]u8
	text := text_in_room("a\nb\nc", room[:])
	defer free(text)
	selection_set(text, 0, 5)
	testing.expect_value(t, lines_indent(text, .Tab), Edit_Problem.Too_Long)
	testing.expect_value(t, as_string(text), "a\nb\nc")
	testing.expect_value(t, text.anchor, 0)
	testing.expect_value(t, text.caret, 5)
	// A tab in place of no selection needs one byte more than the room.
	selection_set(text, 5, 5)
	testing.expect_value(t, text_insert_indent(text, .Tab), Edit_Problem.Too_Long)
	testing.expect_value(t, text_insert_indent(text, Indent_Unit(5)), Edit_Problem.Not_Text)
	testing.expect_value(t, as_string(text), "a\nb\nc")
}

@(test)
a_line_comment_is_added_to_each_line_then_removed :: proc(t: ^testing.T) {
	text := text_of("\tx := 1\n\n\ty := 2")
	defer free(text)
	text_select_all(text)
	testing.expect_value(t, lines_toggle_comment(text, ""), Edit_Problem.Empty)
	testing.expect_value(t, lines_toggle_comment(text, "/ /"), Edit_Problem.Not_Text)
	testing.expect_value(t, lines_toggle_comment(text, "//\n"), Edit_Problem.Not_Text)
	testing.expect_value(t, as_string(text), "\tx := 1\n\n\ty := 2")
	testing.expect_value(t, lines_toggle_comment(text, "//"), Edit_Problem.None)
	// The blank line stays blank.
	testing.expect_value(t, as_string(text), "\t// x := 1\n\n\t// y := 2")
	testing.expect_value(t, text.anchor, 0)
	testing.expect_value(t, text.caret, text_length(text))
	testing.expect_value(t, lines_toggle_comment(text, "//"), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "\tx := 1\n\n\ty := 2")

	// One line commented and one not: both get the prefix.
	mixed := text_of("// a\nb")
	defer free(mixed)
	text_select_all(mixed)
	testing.expect_value(t, lines_toggle_comment(mixed, "//"), Edit_Problem.None)
	testing.expect_value(t, as_string(mixed), "// // a\n// b")

	// Only blank lines: nothing to comment.
	blank := text_of("  \n\t")
	defer free(blank)
	text_select_all(blank)
	testing.expect_value(t, lines_toggle_comment(blank, "//"), Edit_Problem.Empty)
	testing.expect_value(t, as_string(blank), "  \n\t")

	// The prefix at the very end of the text, with no space after it.
	end := text_of("x\n//")
	defer free(end)
	selection_set(end, 3, 3)
	testing.expect_value(t, lines_toggle_comment(end, "//"), Edit_Problem.None)
	testing.expect_value(t, as_string(end), "x\n")
}

@(test)
lines_move_up_and_down_and_stop_at_the_edges :: proc(t: ^testing.T) {
	text := text_of("one\ntwo\nthree")
	defer free(text)
	selection_set(text, 1, 1)
	testing.expect(t, !lines_move(text, .Up))
	testing.expect(t, !lines_move(text, Line_Direction(4)))
	testing.expect_value(t, as_string(text), "one\ntwo\nthree")
	testing.expect(t, lines_move(text, .Down))
	testing.expect_value(t, as_string(text), "two\none\nthree")
	testing.expect_value(t, text.caret, 5)
	// The last line has no line end: the move keeps one between the lines.
	testing.expect(t, lines_move(text, .Down))
	testing.expect_value(t, as_string(text), "two\nthree\none")
	testing.expect_value(t, text.caret, 11)
	testing.expect(t, !lines_move(text, .Down))
	testing.expect(t, lines_move(text, .Up))
	testing.expect_value(t, as_string(text), "two\none\nthree")
	// Two lines at once, with characters past ASCII.
	multi := text_of("é\nà\nz\n")
	defer free(multi)
	selection_set(multi, 0, 6)
	testing.expect(t, lines_move(multi, .Down))
	testing.expect_value(t, as_string(multi), "z\né\nà\n")
	testing.expect_value(t, multi.anchor, 2)
	testing.expect_value(t, multi.caret, 8)
}

@(test)
lines_duplicate_copies_the_lines_and_refuses_with_no_room :: proc(t: ^testing.T) {
	empty := text_of("")
	defer free(empty)
	testing.expect_value(t, lines_duplicate(empty), Edit_Problem.None)
	testing.expect_value(t, as_string(empty), "\n")

	text := text_of("ab\ncd")
	defer free(text)
	selection_set(text, 4, 4)
	testing.expect_value(t, lines_duplicate(text), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "ab\ncd\ncd")
	testing.expect_value(t, text.caret, 7)

	room: [4]u8
	full := text_in_room("abc", room[:])
	defer free(full)
	testing.expect_value(t, lines_duplicate(full), Edit_Problem.Too_Long)
	testing.expect_value(t, as_string(full), "abc")
}

@(test)
the_line_index_finds_a_line_and_its_column :: proc(t: ^testing.T) {
	text := text_of("short\n\tlonger line that wraps")
	defer free(text)
	layout := new(Layout)
	defer free(layout)
	layout_init_buffer(layout, nil)
	testing.expect_value(t, layout_compute(layout, text, 8, .Character), Layout_Problem.None)
	place, found := place_of_line(layout, 1)
	testing.expect(t, found)
	testing.expect_value(t, place, 6)
	place, found = place_of_line(layout, 2)
	testing.expect(t, !found)
	place, found = place_of_line(layout, -1)
	testing.expect(t, !found)
	testing.expect_value(t, place, 0)
	place, found = place_of_line(layout, 0)
	testing.expect(t, found)
	testing.expect_value(t, place, 0)
	// The tab takes 4 cells; the column counts the rows of the line before
	// the row of the place.
	testing.expect_value(t, column_in_line(layout, text, 6), 0)
	testing.expect_value(t, column_in_line(layout, text, 7), 4)
	testing.expect_value(t, column_in_line(layout, text, text_length(text)), 4 + 22)
}

@(test)
a_closing_bracket_after_the_indentation_removes_one_unit :: proc(t: ^testing.T) {
	text := text_of("{\n\t\t")
	defer free(text)
	testing.expect_value(t, text_insert_character_with_indent(text, '}', {unit = .Tab, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "{\n\t}")
	testing.expect_value(t, text.caret, 4)

	// After a character of the line, with no rule of brackets, or over a
	// selection: the bracket goes in as it is.
	after_word := text_of("  x")
	defer free(after_word)
	testing.expect_value(t, text_insert_character_with_indent(after_word, ')', {unit = .Two_Spaces, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(after_word), "  x)")
	plain := text_of("\t")
	defer free(plain)
	testing.expect_value(t, text_insert_character_with_indent(plain, '}', {unit = .Tab}), Edit_Problem.None)
	testing.expect_value(t, as_string(plain), "\t}")
	selected := text_of("\t\t")
	defer free(selected)
	selection_set(selected, 1, 2)
	testing.expect_value(t, text_insert_character_with_indent(selected, ']', {unit = .Tab, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(selected), "\t]")

	// Fewer spaces than a unit: the spaces that are there go.
	short := text_of("   ")
	defer free(short)
	testing.expect_value(t, text_insert_character_with_indent(short, '}', {unit = .Four_Spaces, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(short), "}")

	// An unknown unit removes nothing; the empty text takes the bracket.
	unknown := text_of("\t")
	defer free(unknown)
	testing.expect_value(t, text_insert_character_with_indent(unknown, '}', {unit = Indent_Unit(8), after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(unknown), "\t}")
	empty := text_of("")
	defer free(empty)
	testing.expect_value(t, text_insert_character_with_indent(empty, '}', {unit = .Tab, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(empty), "}")

	// A full text in a fixed room still takes the bracket: the unit goes
	// first.
	room: [2]u8
	full := new(Text)
	defer free(full)
	text_init_buffer(full, room[:])
	testing.expect_value(t, text_insert(full, transmute([]u8)string("\t\t")), Edit_Problem.None)
	testing.expect_value(t, text_insert_character_with_indent(full, '}', {unit = .Tab, after_open_bracket = true}), Edit_Problem.None)
	testing.expect_value(t, as_string(full), "\t}")
}

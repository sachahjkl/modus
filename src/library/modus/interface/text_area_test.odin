#+build !freestanding
package interface

import "core:testing"
import "modus:display"
import "modus:graphics"
import "modus:text_model"

// The tests of the multi-line text input (src/md/features/rich_widgets.md,
// "The multi-line text input"). Its state holds its text and its rows
// inline: each test takes them from the heap.

@(private = "file")
Area_Harness :: struct {
	records: [4096]Draw_Record,
	text:    [32768]u8,
	table:   Draw_Table,
	state:   Interface_State,
	input:   Input,
	area:    ^Text_Area_State,
}

@(private = "file")
AREA :: Area{0, 0, 400, 200}

@(private = "file")
area_identity :: proc() -> Element_Identity {
	return identity("text area")
}

@(private = "file")
harness_new :: proc(text := "") -> ^Area_Harness {
	h := new(Area_Harness)
	h.table = Draw_Table{records = h.records[:], text = h.text[:]}
	h.area = new(Text_Area_State)
	h.state.focus = area_identity()
	if text != "" {
		problem := text_area_set(h.area, transmute([]u8)text)
		assert(problem == .None)
	}
	return h
}

@(private = "file")
harness_free :: proc(h: ^Area_Harness) {
	free(h.area)
	free(h)
}

// frame_run draws one frame of the multi-line text input with the input of
// the harness, then empties the input.
@(private = "file")
frame_run :: proc(h: ^Area_Harness, area := AREA, line_numbers := false) -> (result: Element_Result, frame: Frame) {
	frame = frame_begin(&h.table, &h.state, &h.input)
	result = text_area(&frame, area, area_identity(), h.area, line_numbers = line_numbers)
	frame_end(&frame)
	h.input = {}
	return
}

@(private = "file")
keys_give :: proc(h: ^Area_Harness, presses: ..Key_Press) {
	h.input = {}
	for press in presses {
		assert(input_key_add(&h.input, press))
	}
}

@(private = "file")
caret_place :: proc(h: ^Area_Harness, place: int) {
	text_model.selection_set(&h.area.text, place, place)
}

@(private = "file")
advance_of_cells :: proc() -> int {
	return max(graphics.cell_advance(font_text_size({})), 1)
}

@(test)
a_control_character_and_a_key_with_control_or_alt_are_refused_and_left_untaken :: proc(t: ^testing.T) {
	h := harness_new("ab")
	defer harness_free(h)
	refused := [?]Key_Press {
		{character = 0x07}, // Bell.
		{character = 0x0D}, // A carriage return with no code of Enter.
		{character = 0x1B}, // Escape as a character.
		{character = 0x7F}, // Delete as a character.
		{character = 0x85}, // A control character past ASCII.
		{character = 0xD800}, // A surrogate: no character.
		{character = 0x110000}, // Past the last code point.
		{character = -1},
		{character = 'x', modifiers = display.MODIFIER_CONTROL},
		{character = 'x', modifiers = display.MODIFIER_ALT},
	}
	for press in refused {
		keys_give(h, press)
		frame := frame_begin(&h.table, &h.state, &h.input)
		result := text_area(&frame, AREA, area_identity(), h.area)
		taken := h.input.keys[0].taken
		frame_end(&frame)
		h.input = {}
		testing.expect(t, !result.changed)
		testing.expect(t, !taken)
		testing.expect_value(t, text_area_text(h.area), "ab")
	}
}

@(test)
typed_characters_go_in_as_utf8_and_moves_go_by_character_and_by_word :: proc(t: ^testing.T) {
	h := harness_new()
	defer harness_free(h)
	keys_give(h, {character = 'h'}, {character = 0xE9}, {character = ' '}, {character = 0x20AC}, {character = 'x'})
	result, _ := frame_run(h)
	testing.expect(t, result.changed)
	testing.expect_value(t, text_area_text(h.area), "hé €x")
	testing.expect_value(t, h.area.text.caret, 8)
	testing.expect_value(t, h.area.caret_character, 5)
	// Left goes over a whole character: never inside the three bytes of €.
	keys_give(h, {code = display.KEY_LEFT}, {code = display.KEY_LEFT})
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 4)
	keys_give(h, {code = display.KEY_LEFT})
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 3)
	keys_give(h, {code = display.KEY_LEFT})
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 1)
	// Control with Right: the end of the word after.
	keys_give(h, {code = display.KEY_RIGHT, modifiers = display.MODIFIER_CONTROL})
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 3)
	// Shift extends, then a typed character replaces the selection.
	keys_give(h, {code = display.KEY_HOME}, {code = display.KEY_RIGHT, modifiers = display.MODIFIER_SHIFT | display.MODIFIER_CONTROL}, {character = 'Z'})
	frame_run(h)
	testing.expect_value(t, text_area_text(h.area), "Z €x")
}

@(test)
removals_at_the_edges_change_nothing_and_control_removes_a_word :: proc(t: ^testing.T) {
	h := harness_new("one two")
	defer harness_free(h)
	caret_place(h, 0)
	keys_give(h, {code = display.KEY_BACKSPACE})
	result, _ := frame_run(h)
	testing.expect(t, !result.changed)
	caret_place(h, 7)
	keys_give(h, {code = display.KEY_DELETE})
	result, _ = frame_run(h)
	testing.expect(t, !result.changed)
	testing.expect_value(t, text_area_text(h.area), "one two")
	keys_give(h, {code = display.KEY_BACKSPACE, modifiers = display.MODIFIER_CONTROL})
	result, _ = frame_run(h)
	testing.expect(t, result.changed)
	testing.expect_value(t, text_area_text(h.area), "one ")
	caret_place(h, 0)
	keys_give(h, {code = display.KEY_DELETE, modifiers = display.MODIFIER_CONTROL})
	frame_run(h)
	testing.expect_value(t, text_area_text(h.area), " ")
}

@(test)
escape_with_no_selection_stays_for_the_window_and_ends_a_selection :: proc(t: ^testing.T) {
	h := harness_new("abc")
	defer harness_free(h)
	keys_give(h, {code = display.KEY_ESCAPE})
	frame := frame_begin(&h.table, &h.state, &h.input)
	text_area(&frame, AREA, area_identity(), h.area)
	testing.expect(t, !h.input.keys[0].taken)
	frame_end(&frame)
	text_model.selection_set(&h.area.text, 0, 2)
	keys_give(h, {code = display.KEY_ESCAPE})
	frame_run(h)
	testing.expect_value(t, text_model.selection_count(&h.area.text), 0)
	testing.expect_value(t, h.area.text.caret, 2)
}

@(test)
a_long_line_wraps_by_word_and_the_numbers_stay_on_first_rows :: proc(t: ^testing.T) {
	h := harness_new("alpha beta gamma delta epsilon zeta eta theta\nshort")
	defer harness_free(h)
	frame_run(h, area = {0, 0, 120, 200}, line_numbers = true)
	layout := &h.area.layout
	testing.expect_value(t, layout.line_count, 2)
	testing.expect(t, layout.row_count > 2)
	testing.expect_value(t, layout.wrap, text_model.Wrap.Word)
	// Each row but the first of a line starts after a space: no word is cut.
	for row in 1 ..< layout.row_count {
		if !text_model.row_first_of_line(layout, row) {
			testing.expect_value(t, text_model.byte_at(&h.area.text, int(layout.rows[row].start) - 1), ' ')
		}
	}
	// Up and Down go by display row, not by line.
	caret_place(h, 0)
	keys_give(h, {code = display.KEY_DOWN})
	frame_run(h, area = {0, 0, 120, 200}, line_numbers = true)
	testing.expect_value(t, text_model.row_of(layout, h.area.text.caret), 1)
	testing.expect_value(t, int(layout.rows[1].line), 0)
}

@(test)
lines_past_the_old_bound_of_256_each_keep_their_row :: proc(t: ^testing.T) {
	LINES :: 300
	bytes := make([]u8, 2 * LINES - 1)
	defer delete(bytes)
	for index in 0 ..< LINES {
		bytes[2 * index] = 'a' + u8(index % 26)
		if index + 1 < LINES {
			bytes[2 * index + 1] = '\n'
		}
	}
	h := harness_new(string(bytes))
	defer harness_free(h)
	frame_run(h, line_numbers = true)
	testing.expect_value(t, h.area.layout.line_count, LINES)
	testing.expect_value(t, h.area.layout.row_count, LINES)
	keys_give(h, {code = display.KEY_HOME, modifiers = display.MODIFIER_CONTROL})
	frame_run(h, line_numbers = true)
	testing.expect_value(t, h.area.top_row, 0)
	keys_give(h, {code = display.KEY_END, modifiers = display.MODIFIER_CONTROL})
	frame_run(h, line_numbers = true)
	testing.expect_value(t, h.area.text.caret, len(bytes))
	// The view follows the caret to the last line.
	last_row := text_model.row_of(&h.area.layout, h.area.text.caret)
	testing.expect_value(t, last_row, LINES - 1)
	testing.expect(t, h.area.top_row <= last_row)
	testing.expect(t, h.area.top_row > LINES - 20)
	// A typed key on the last line stays there.
	keys_give(h, {character = '!'})
	frame_run(h, line_numbers = true)
	testing.expect_value(t, text_model.byte_at(&h.area.text, len(bytes)), '!')
}

@(test)
the_rows_are_computed_at_a_change_and_not_in_a_frame_with_none :: proc(t: ^testing.T) {
	h := harness_new("one\ntwo")
	defer harness_free(h)
	frame_run(h)
	testing.expect_value(t, h.area.layout.line_count, 2)
	// A mark that only a new layout removes.
	h.area.layout.line_count = 777
	frame_run(h)
	h.input = {pointer_x = 10, pointer_y = 10, pointer_known = true}
	frame_run(h)
	testing.expect_value(t, h.area.layout.line_count, 777)
	// A new width of the rows makes a layout.
	frame_run(h, area = {0, 0, 300, 200})
	testing.expect_value(t, h.area.layout.line_count, 2)
	h.area.layout.line_count = 777
	keys_give(h, {character = 'x'})
	frame_run(h, area = {0, 0, 300, 200})
	testing.expect_value(t, h.area.layout.line_count, 2)
}

@(test)
a_press_places_the_caret_by_the_cells_of_the_font :: proc(t: ^testing.T) {
	h := harness_new("aé€b\nsecond")
	defer harness_free(h)
	frame_run(h)
	advance := advance_of_cells()
	text_x := AREA.x + 1 + TEXT_AREA_TEXT_MARGIN
	text_y := AREA.y + 4
	Case :: struct {
		column, row: int,
		place:       int,
	}
	cases := [?]Case {
		{0, 0, 0},
		{1, 0, 1}, // After a.
		{2, 0, 3}, // After é: two bytes.
		{3, 0, 6}, // After €: three bytes.
		{4, 0, 7}, // The end of the line.
		{40, 0, 7}, // Past the end: the end of the line.
		{3, 1, 11},
	}
	for item in cases {
		h.state.click_count = 0
		h.input = {pointer_x = text_x + item.column * advance + 1, pointer_y = text_y + item.row * TEXT_AREA_ROW_HEIGHT + 2, pointer_known = true, pressed = true, button_held = true}
		frame_run(h)
		testing.expect_value(t, h.area.text.caret, item.place)
		testing.expect_value(t, h.area.text.anchor, item.place)
	}
	// A press left of the text and above it.
	h.state.click_count = 0
	h.input = {pointer_x = AREA.x + 2, pointer_y = AREA.y + 1, pointer_known = true, pressed = true, button_held = true}
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 0)
	// A drag with the button held selects to the pointer.
	h.input = {pointer_x = text_x + 2 * advance + 1, pointer_y = text_y + 2, pointer_known = true, button_held = true}
	frame_run(h)
	testing.expect_value(t, h.area.text.anchor, 0)
	testing.expect_value(t, h.area.text.caret, 3)
	// The button up ends the drag: a move then selects nothing more.
	h.input = {pointer_x = text_x + 2, pointer_y = text_y + 2, pointer_known = true, released = true}
	frame_run(h)
	h.input = {pointer_x = text_x + 4 * advance, pointer_y = text_y + 2, pointer_known = true}
	frame_run(h)
	testing.expect_value(t, h.area.text.caret, 3)
}

@(test)
a_double_press_selects_a_word_and_a_triple_press_its_line :: proc(t: ^testing.T) {
	h := harness_new("one two\nthree")
	defer harness_free(h)
	frame_run(h)
	advance := advance_of_cells()
	press := Input{pointer_x = AREA.x + 1 + TEXT_AREA_TEXT_MARGIN + 5 * advance + 1, pointer_y = AREA.y + 6, pointer_known = true, pressed = true, button_held = true}
	h.input = press
	frame_run(h)
	h.input = {pointer_x = press.pointer_x, pointer_y = press.pointer_y, pointer_known = true, released = true}
	frame_run(h)
	h.input = press
	frame_run(h)
	first, last := text_model.selection(&h.area.text)
	testing.expect_value(t, first, 4)
	testing.expect_value(t, last, 7)
	h.input = {pointer_x = press.pointer_x, pointer_y = press.pointer_y, pointer_known = true, released = true}
	frame_run(h)
	h.input = press
	frame_run(h)
	first, last = text_model.selection(&h.area.text)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, last, 8)
}

@(test)
a_copy_gives_the_selection_or_nothing_and_a_cut_waits_for_its_copy :: proc(t: ^testing.T) {
	h := harness_new("one two three")
	defer harness_free(h)
	// No selection: no copy, and the window declines it.
	h.input = {copy_asked = true, copy_action = .Copy}
	_, frame := frame_run(h)
	testing.expect(t, !frame.copy_given)
	testing.expect(t, frame.cut_area == nil)
	// A copy of the selection: the slice of the selected bytes.
	text_model.selection_set(&h.area.text, 4, 7)
	h.input = {copy_asked = true, copy_action = .Copy}
	_, frame = frame_run(h)
	testing.expect(t, frame.copy_given)
	testing.expect_value(t, string(frame.copied), "two")
	testing.expect(t, frame.cut_area == nil)
	testing.expect_value(t, text_area_text(h.area), "one two three")
	// A cut gives the same slice and removes nothing in its frame.
	h.input = {copy_asked = true, copy_action = .Cut}
	result: Element_Result
	result, frame = frame_run(h)
	testing.expect(t, !result.changed)
	testing.expect_value(t, string(frame.copied), "two")
	testing.expect(t, frame.cut_area == h.area)
	testing.expect_value(t, text_area_text(h.area), "one two three")
	// The copy went: the selection goes, and the next frame says changed.
	text_area_cut_sent(frame.cut_area)
	result, _ = frame_run(h)
	testing.expect(t, result.changed)
	testing.expect_value(t, text_area_text(h.area), "one  three")
	testing.expect_value(t, h.area.text.caret, 4)
	result, _ = frame_run(h)
	testing.expect(t, !result.changed)
	// A second report of the same cut removes nothing more.
	text_area_cut_sent(h.area)
	testing.expect_value(t, text_area_text(h.area), "one  three")
	// An element with no focus takes no copy.
	h.state.focus = identity("another element")
	text_model.selection_set(&h.area.text, 0, 3)
	h.input = {copy_asked = true, copy_action = .Copy}
	_, frame = frame_run(h)
	testing.expect(t, !frame.copy_given)
}

@(test)
a_set_refuses_what_is_not_text_and_keeps_the_text :: proc(t: ^testing.T) {
	h := harness_new("kept")
	defer harness_free(h)
	for bytes in ([?]string{"\r\n", "a\x00", "\xff", "\xc3", "\x1b[2J"}) {
		testing.expect_value(t, text_area_set(h.area, transmute([]u8)bytes), text_model.Edit_Problem.Not_Text)
		testing.expect_value(t, text_area_text(h.area), "kept")
	}
	testing.expect_value(t, text_area_set(h.area, nil), text_model.Edit_Problem.None)
	testing.expect_value(t, text_area_text(h.area), "")
	testing.expect_value(t, h.area.text.caret, 0)
	frame_run(h)
	testing.expect_value(t, h.area.layout.row_count, 1)
}

@(test)
the_wheel_moves_the_view_inside_its_rows :: proc(t: ^testing.T) {
	bytes: [99]u8
	for index in 0 ..< len(bytes) {
		bytes[index] = index % 2 == 0 ? 'x' : '\n'
	}
	h := harness_new(string(bytes[:]))
	defer harness_free(h)
	frame_run(h)
	visible := max((AREA.height - 8) / TEXT_AREA_ROW_HEIGHT, 1)
	top_most := h.area.layout.row_count - visible
	for wheel in ([?]int{-1, min(int) / 2}) {
		h.input = {pointer_x = 20, pointer_y = 20, pointer_known = true, wheel = wheel}
		frame_run(h)
		testing.expect_value(t, h.area.top_row, 0)
	}
	h.input = {pointer_x = 20, pointer_y = 20, pointer_known = true, wheel = 3}
	frame_run(h)
	testing.expect_value(t, h.area.top_row, 3)
	h.input = {pointer_x = 20, pointer_y = 20, pointer_known = true, wheel = max(int) / 2}
	frame_run(h)
	testing.expect_value(t, h.area.top_row, top_most)
}

// A growth of the tests: a slice of the heap that grows to a budget, as an
// arena does.
@(private = "file")
Test_Budget :: struct {
	backing: []u8,
	moves:   int,
}

@(private = "file")
bytes_grow :: proc "contextless" (user_data: rawptr, current: []u8, minimum: int) -> (grown: []u8, ok: bool) {
	budget := (^Test_Budget)(user_data)
	if minimum > len(budget.backing) {
		return nil, false
	}
	budget.moves += 1
	return budget.backing[:minimum], true
}

@(private = "file")
rows_grow :: proc "contextless" (user_data: rawptr, current: []text_model.Row, minimum: int) -> (grown: []text_model.Row, ok: bool) {
	budget := (^Test_Budget)(user_data)
	if minimum * size_of(text_model.Row) > len(budget.backing) {
		return nil, false
	}
	budget.moves += 1
	return ([^]text_model.Row)(raw_data(budget.backing))[:minimum], true
}

@(test)
the_inline_tier_refuses_a_key_with_no_growth_and_a_growth_goes_on_counted :: proc(t: ^testing.T) {
	// The bound of the inline tier: line ends only, the worst text for the
	// rows.
	full := make([]u8, text_model.TEXT_CAPACITY)
	defer delete(full)
	for index in 0 ..< len(full) {
		full[index] = '\n'
	}
	h := harness_new()
	defer harness_free(h)
	testing.expect_value(t, text_area_set(h.area, full), text_model.Edit_Problem.None)
	frame_run(h)
	testing.expect_value(t, h.area.layout.row_count, text_model.TEXT_CAPACITY + 1)
	keys_give(h, {character = 'x'})
	result, _ := frame_run(h)
	testing.expect(t, !result.changed)
	testing.expect_value(t, text_model.text_length(&h.area.text), text_model.TEXT_CAPACITY)
	testing.expect_value(t, h.area.text.tier_moves, 0)
	testing.expect_value(t, h.area.layout.tier_moves, 0)

	// With a growth: one past the inline tier, then more lines than the
	// inline rows.
	text_budget := Test_Budget{backing = make([]u8, 4 * text_model.TEXT_CAPACITY)}
	defer delete(text_budget.backing)
	row_budget := Test_Budget{backing = make([]u8, 4 * text_model.ROW_CAPACITY * size_of(text_model.Row))}
	defer delete(row_budget.backing)
	text_area_init(h.area, bytes_grow, &text_budget, rows_grow, &row_budget)
	testing.expect_value(t, text_area_set(h.area, full), text_model.Edit_Problem.None)
	keys_give(h, {code = display.KEY_ENTER})
	result, _ = frame_run(h)
	testing.expect(t, result.changed)
	testing.expect_value(t, text_model.text_length(&h.area.text), text_model.TEXT_CAPACITY + 1)
	testing.expect(t, h.area.text.tier_moves > 0)
	testing.expect_value(t, h.area.layout.row_count, text_model.TEXT_CAPACITY + 2)
	testing.expect(t, h.area.layout.tier_moves > 0)
	testing.expect_value(t, int(h.area.layout.rows[h.area.layout.row_count - 1].line), text_model.TEXT_CAPACITY + 1)
}

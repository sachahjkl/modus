#+build !freestanding
package terminal_process

import "core:strings"
import "core:sync"
import "core:testing"
import "modus:display"
import terminal "modus:terminal"

// The lines and the view are the state of the module: the test runner
// runs the tests on several threads, so one test at a time holds them.
@(private = "file")
wrap_state_lock: sync.Mutex

// The kept areas of a terminal with no line, and a view of the size in
// cells: the areas are those of the start objects of the module.
@(private = "file")
wrap_start :: proc(column_count, row_count: int) {
	sync.mutex_lock(&wrap_state_lock)
	lines = raw_data(make([]Line, LINE_CAPACITY))
	runs = raw_data(make([]Run, RUN_CAPACITY))
	bytes = make([]u8, BYTE_CAPACITY)
	lines_written, runs_written, bytes_written, oldest = 0, 0, 0, 0
	line_flows = {}
	edit_line, hint_line, status_line = {}, {}, {}
	columns, rows = column_count, row_count
	request = {follow = true}
	view = {}
}

@(private = "file")
wrap_end :: proc() {
	free(lines)
	free(runs)
	delete(bytes)
	sync.mutex_unlock(&wrap_state_lock)
}

// wrap_line keeps a whole line, as a Text record with End_Line.
@(private = "file")
wrap_line :: proc(text: string) {
	keep(transmute([]u8)text, nil, {flags = {.End_Line}})
}

// wrap_part keeps a run of the line that the process writes now.
@(private = "file")
wrap_part :: proc(text: string) {
	keep(transmute([]u8)text, nil, {})
}

// row_text gives the characters of a row of the view, with no empty cell
// at its end: the trail of a wide character is a space.
@(private = "file")
row_text :: proc(row: int) -> string {
	builder := strings.builder_make(context.temp_allocator)
	last := 0
	for cell, column in view.cells[row][:columns] {
		if cell.character != 0 {
			last = column + 1
		}
	}
	for cell in view.cells[row][:last] {
		strings.write_rune(&builder, cell.character == 0 ? '.' : cell.character)
	}
	return strings.trim_right(strings.to_string(builder), " ")
}

@(private = "file")
rows_expect :: proc(t: ^testing.T, expected: []string, location := #caller_location) {
	for text, row in expected {
		testing.expectf(t, row_text(row) == text, "row %d: %q, not %q", row, row_text(row), text, loc = location)
	}
}

// The edges of the width: an empty line takes one row, a line of exactly
// the columns one row, one character more two rows.
@(test)
a_line_wraps_at_the_last_column :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_line("")
	wrap_line("0123456789")
	wrap_line("0123456789A")
	view_make()
	rows_expect(t, {"", "0123456789", "0123456789", "A", ""})
	testing.expect_value(t, view.text_lines, 3)
	testing.expect_value(t, line_rows(0), 1)
	testing.expect_value(t, line_rows(1), 1)
	testing.expect_value(t, line_rows(2), 2)
	// No mark of a cut: the last column holds the character of the line.
	testing.expect_value(t, view.cells[1][9].character, '9')
}

// A line of many rows, and a line of one column: each character a row,
// a wide one too, which a grid of one column draws in its one cell.
@(test)
a_long_line_takes_each_row_that_it_needs :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_line(strings.repeat("a", 35, context.temp_allocator))
	view_make()
	rows_expect(t, {"aaaaaaaaaa", "aaaaaaaaaa", "aaaaaaaaaa", "aaaaa", ""})
	testing.expect_value(t, line_rows(0), 4)
	wrap_end()
	wrap_start(1, 8)
	wrap_line("a日b")
	view_make()
	rows_expect(t, {"a", "日", "b", ""})
}

// A wide character that finds one column left starts the next row, and
// the column stays empty: no half of it is alone at the edge.
@(test)
a_wide_character_at_the_edge_starts_the_next_row :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_line("abcdefghi日本")
	wrap_line("abcdefgh日本")
	view_make()
	rows_expect(t, {"abcdefghi", "日 本", "abcdefgh日", "本", ""})
	testing.expect_value(t, view.cells[0][9].character, 0)
	testing.expect_value(t, line_rows(0), 2)
	testing.expect_value(t, line_rows(1), 2)
}

// A resize lays the kept lines out again: narrower, then wider than at
// the start, the rows are those of the new columns.
@(test)
a_resize_wraps_the_kept_lines_again :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_line("0123456789ABCDE")
	wrap_line("xy")
	view_make()
	rows_expect(t, {"0123456789", "ABCDE", "xy", ""})
	columns = 4
	view_make()
	rows_expect(t, {"0123", "4567", "89AB", "CDE", "xy", ""})
	testing.expect_value(t, line_rows(0), 4)
	columns = 20
	view_make()
	rows_expect(t, {"0123456789ABCDE", "xy", ""})
	testing.expect_value(t, line_rows(0), 1)
}

// The line that the process writes gains runs: its rows grow from the
// flow that the terminal kept.
@(test)
the_rows_of_a_line_follow_its_new_runs :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_part("01234567")
	view_make()
	testing.expect_value(t, line_rows(0), 1)
	wrap_part("89AB")
	view_make()
	testing.expect_value(t, line_rows(0), 2)
	rows_expect(t, {"0123456789", "AB", ""})
}

// A line that grows after a resize: its kept flow is of the columns
// before, so the rows are counted again from the first byte at the new
// columns, then go on from that flow as the line grows.
@(test)
a_line_that_grows_after_a_resize_takes_the_new_columns :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_part("0123456789AB") // 2 rows of 10.
	view_make()
	testing.expect_value(t, line_rows(0), 2)
	columns = 4
	wrap_part("CD")
	view_make()
	// 14 characters at 4 columns: 4 rows.
	testing.expect_value(t, line_rows(0), 4)
	rows_expect(t, {"0123", "4567", "89AB", "CD", ""})
	wrap_part("EF")
	view_make()
	testing.expect_value(t, line_rows(0), 4)
	wrap_part("G")
	testing.expect_value(t, line_rows(0), 5)
	columns = 20
	testing.expect_value(t, line_rows(0), 1)
}

// The view that follows ends at the last row: its first row can be a row
// inside a line, and the rows above it are the rows of that line.
@(test)
the_view_that_follows_shows_the_last_rows :: proc(t: ^testing.T) {
	wrap_start(10, 4)
	defer wrap_end()
	wrap_line(strings.repeat("a", 35, context.temp_allocator))
	wrap_line("b")
	view_make()
	rows_expect(t, {"aaaaaaaaaa", "aaaaaaaaaa", "aaaaa", "b"})
	testing.expect_value(t, view.top, 0)
	testing.expect_value(t, view.text_lines, 2)
	// The two lines hold 5 rows: only the last one fits whole.
	testing.expect_value(t, view.follow_line, 1)
}

// The view held at a line shows it from its first row, and Page Up and
// Page Down move by the rows of the view, not by a count of lines that
// can be taller than the view.
@(test)
the_held_view_moves_by_the_rows_of_its_lines :: proc(t: ^testing.T) {
	wrap_start(5, 6)
	defer wrap_end()
	for index in 0 ..< 20 {
		wrap_line(index % 2 == 0 ? "lineAline" : "x")
	}
	// 10 lines of 2 rows, 10 of 1 row: 30 rows.
	view_make()
	testing.expect_value(t, view.top, 16)
	testing.expect_value(t, view.follow_line, 16)
	request = {follow = false, top = 4}
	view_make()
	rows_expect(t, {"lineA", "line", "x", "lineA", "line", "x"})
	testing.expect_value(t, view.top, 4)
	testing.expect_value(t, view.text_lines, 4)
	// Page Down: the last line of the view at its top.
	request.top = u64(i64(view.top) + page_move(display.KEY_PAGE_DOWN))
	view_make()
	testing.expect_value(t, view.top, 7)
	rows_expect(t, {"x", "lineA", "line", "x", "lineA", "line"})
	// Page Up: the rows above line 7 that fill 5 rows: lines 4 to 6.
	testing.expect_value(t, view.page_up_line, 4)
	testing.expect_value(t, page_move(display.KEY_PAGE_UP), -3)
	// A held view whose rows reach the end is the view that follows.
	request.top = 19
	view_make()
	testing.expect_value(t, view.top, 16)
}

// A line whose runs the areas lost is one empty row; a view held before
// the oldest line keeps its cells.
@(test)
a_lost_line_is_one_empty_row :: proc(t: ^testing.T) {
	wrap_start(10, 4)
	defer wrap_end()
	wrap_line("first")
	wrap_line("second")
	// The runs of line 0 are past the areas: as after RUN_CAPACITY runs.
	runs_written += RUN_CAPACITY
	testing.expect(t, !line_valid(0))
	testing.expect_value(t, line_rows(0), 1)
	view_make()
	testing.expect_value(t, row_text(0), "")
}

// The rows of a line have no bound but the line: a line of the most runs
// at one column takes one row for each character, and the view shows its
// last rows.
@(test)
the_longest_line_at_one_column :: proc(t: ^testing.T) {
	wrap_start(1, 3)
	defer wrap_end()
	text := strings.repeat("z", terminal.RUN_LIMIT, context.temp_allocator)
	for _ in 0 ..< LINE_RUNS - 1 {
		wrap_part(text)
	}
	wrap_line("xyz")
	count := (LINE_RUNS - 1) * terminal.RUN_LIMIT + 3
	testing.expect_value(t, line_rows(0), count)
	view_make()
	rows_expect(t, {"x", "y", "z"})
	testing.expect_value(t, view.top, 0)
	testing.expect_value(t, view.follow_line, 1)
}

// Page Up from a line under a line taller than the page: the rows above the
// view are that one line, which does not fit whole, so the move is the one
// line at least, and the view starts at the first row of the tall line.
@(test)
page_up_moves_one_line_at_least :: proc(t: ^testing.T) {
	wrap_start(5, 4)
	defer wrap_end()
	wrap_line("a")
	wrap_line("b")
	wrap_line(strings.repeat("L", 20, context.temp_allocator)) // 4 rows.
	for text in ([?]string{"c", "d", "e", "f", "g", "h"}) {
		wrap_line(text)
	}
	request = {follow = false, top = 3}
	view_make()
	testing.expect_value(t, view.top, 3)
	testing.expect_value(t, view.page_up_line, 3)
	testing.expect_value(t, page_move(display.KEY_PAGE_UP), -1)
	request.top = u64(i64(view.top) + page_move(display.KEY_PAGE_UP))
	view_make()
	rows_expect(t, {"LLLLL", "LLLLL", "LLLLL", "LLLLL"})
	testing.expect_value(t, view.text_lines, 1)
}

// Page Down from a view that shows one line, a line taller than the view:
// the move is one line, so the next line comes to the top.
@(test)
page_down_moves_one_line_at_least :: proc(t: ^testing.T) {
	wrap_start(5, 3)
	defer wrap_end()
	wrap_line(strings.repeat("T", 25, context.temp_allocator)) // 5 rows.
	for text in ([?]string{"n", "o", "p", "q"}) {
		wrap_line(text)
	}
	request = {follow = false, top = 0}
	view_make()
	testing.expect_value(t, view.top, 0)
	testing.expect_value(t, view.text_lines, 1)
	rows_expect(t, {"TTTTT", "TTTTT", "TTTTT"})
	testing.expect_value(t, page_move(display.KEY_PAGE_DOWN), 1)
	request.top = u64(i64(view.top) + page_move(display.KEY_PAGE_DOWN))
	view_make()
	testing.expect_value(t, view.top, 1)
	rows_expect(t, {"n", "o", "p"})
}

// Two lines whose numbers differ by LINE_FLOW_COUNT take the same place of
// the kept flows: each one asked in turn gives its own rows.
@(test)
two_lines_of_one_kept_place_give_their_own_rows :: proc(t: ^testing.T) {
	wrap_start(10, 8)
	defer wrap_end()
	wrap_line(strings.repeat("a", 25, context.temp_allocator)) // 3 rows.
	for _ in 1 ..< LINE_FLOW_COUNT {
		wrap_line("x")
	}
	wrap_line(strings.repeat("b", 5, context.temp_allocator)) // 1 row.
	for _ in 0 ..< 2 {
		testing.expect_value(t, line_rows(0), 3)
		testing.expect_value(t, line_rows(LINE_FLOW_COUNT), 1)
	}
	testing.expect_value(t, line_rows(0), 3)
}

// The view that follows with an edit line: the edit line and the free row
// under it end the view, and the text above them starts inside a line.
@(test)
the_view_that_follows_ends_with_the_edit_line :: proc(t: ^testing.T) {
	wrap_start(10, 5)
	defer wrap_end()
	wrap_line(strings.repeat("a", 25, context.temp_allocator)) // 3 rows.
	wrap_line("b")
	prompt := "> ab"
	edit_line.length = copy(edit_line.text[:], prompt)
	edit_line.has_cursor = true
	edit_line.cursor = edit_line.length
	view_make()
	// 2 rows under the text: the room of the text is 3 rows.
	follow_top, follow_skip := lines_start_before(view.count, rows - 2)
	testing.expect_value(t, follow_top, 0)
	testing.expect_value(t, follow_skip, 1)
	// The two lines take 4 rows: both fit in the 5 rows of the view.
	testing.expect_value(t, view.follow_line, 0)
	testing.expect_value(t, view.top, 0)
	testing.expect_value(t, view.text_lines, 2)
	rows_expect(t, {"aaaaaaaaaa", "aaaaa", "b", "> ab", ""})
}

// A held view whose line the areas no longer hold keeps its cells, and says
// that its lines are gone.
@(test)
a_held_view_below_the_oldest_line_is_gone :: proc(t: ^testing.T) {
	wrap_start(10, 2)
	defer wrap_end()
	for text in ([?]string{"zero", "one", "two", "three", "four"}) {
		wrap_line(text)
	}
	request = {follow = false, top = 0}
	view_make()
	testing.expect(t, !view.gone)
	rows_expect(t, {"zero", "one"})
	oldest = 2 // As after the areas started again over the lines 0 and 1.
	view_make()
	testing.expect(t, view.gone)
	testing.expect_value(t, view.text_lines, 0)
	rows_expect(t, {"zero", "one"})
}

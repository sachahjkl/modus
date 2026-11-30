#+build !freestanding
package interface

import "core:strings"
import "core:testing"
import "modus:display"

// The options of a large table: the cells of the rows in view only, one
// chosen row, columns that the caller draws, and the page keys.

@(private = "file")
Table_Harness :: struct {
	records: [4096]Draw_Record,
	text:    [32768]u8,
	table:   Draw_Table,
	state:   Interface_State,
	input:   Input,
}

@(private = "file")
TABLE_AREA :: Area{0, 0, 300, 2 + DATA_TABLE_HEADER_HEIGHT + 4 * DATA_TABLE_ROW_HEIGHT}

@(private = "file")
table_columns := [2]Data_Table_Column{{title = "Name", min_width = 80}, {title = "Text", min_width = 80}}

// table_frame draws one frame of a table of row_count rows whose caller
// gives the cells of rows first ..< first + len(cells) / 2.
@(private = "file")
table_frame :: proc(h: ^Table_Harness, state: ^Data_Table_State, row_count: int, cells: []string, options: Data_Table_Options) -> (result: Data_Table_Result, text: string) {
	h.table = Draw_Table{records = h.records[:], text = h.text[:]}
	widths := [2]int{120, 160}
	frame := frame_begin(&h.table, &h.state, &h.input)
	result = data_table(&frame, TABLE_AREA, identity("large"), table_columns[:], widths[:], row_count, cells, nil, state, false, options)
	frame_end(&frame)
	h.input = {}
	return result, string(h.text[:h.table.text_count])
}

@(private = "file")
key_add :: proc(h: ^Table_Harness, code: u32) {
	h.input.keys[h.input.key_count] = {code = code}
	h.input.key_count += 1
}

// The visible rows: one row for an area of no body, and the whole rows of
// the area.
@(test)
data_table_visible_rows_counts_the_whole_rows :: proc(t: ^testing.T) {
	testing.expect_value(t, data_table_visible_rows({}), 1)
	testing.expect_value(t, data_table_visible_rows({0, 0, 100, DATA_TABLE_HEADER_HEIGHT + 2 + DATA_TABLE_ROW_HEIGHT - 1}), 1)
	testing.expect_value(t, data_table_visible_rows(TABLE_AREA), 4)
}

// A table with no row draws no cell, and gives no cell place.
@(test)
data_table_of_no_row_draws_no_cell :: proc(t: ^testing.T) {
	h: Table_Harness
	state: Data_Table_State
	result, text := table_frame(&h, &state, 0, nil, {chosen_is_active = true})
	testing.expect(t, !result.selection_changed)
	testing.expect_value(t, result.first_row, 0)
	testing.expect(t, strings.contains(text, "Name") && !strings.contains(text, "row"))
	_, ok := data_table_cell(result, 0, 2)
	testing.expect(t, !ok, "a column past the columns has a cell")
	_, ok = data_table_cell(result, -1, 0)
	testing.expect(t, !ok, "a row before the view has a cell")
}

// The caller gives the cells of the rows in view only: the table reads the
// cells from cells_first_row, draws no cell of a row that has none, and
// draws no text in a column of the caller.
@(test)
data_table_reads_the_cells_of_the_view_only :: proc(t: ^testing.T) {
	h: Table_Harness
	state := Data_Table_State{scroll_row = 1000}
	cells := [?]string{"row 1000", "text 1000", "row 1001", "text 1001", "row 1002", "text 1002"}
	result, text := table_frame(&h, &state, 100_000, cells[:], {cells_first_row = 1000, columns_drawn_by_caller = {1}, chosen_is_active = true})
	testing.expect_value(t, result.first_row, 1000)
	testing.expect_value(t, result.visible_rows, 4)
	testing.expect(t, strings.contains(text, "row 1000") && strings.contains(text, "row 1002"))
	testing.expect(t, !strings.contains(text, "text 100"), "a column of the caller has a text of the table")
	cell, ok := data_table_cell(result, 1001, 1)
	testing.expect(t, ok && cell.y == result.body.y + DATA_TABLE_ROW_HEIGHT && cell.x == result.column_x[1] + 6)
	_, ok = data_table_cell(result, 1005, 0)
	testing.expect(t, !ok, "a row past the view has a cell")

	// Cells that start after the first row in view: the rows before them
	// draw no cell, and no cell of another row takes their place.
	state.scroll_row = 999
	_, shifted := table_frame(&h, &state, 100_000, cells[:], {cells_first_row = 1000})
	testing.expect(t, strings.contains(shifted, "row 1000"))
	testing.expect_value(t, strings.count(shifted, "row 100"), 3)
}

// One chosen row: the keys move it, the page keys by the rows in view,
// selection_changed says when it moved, and a key that moves nothing at
// an edge says nothing.
@(test)
data_table_moves_the_chosen_row_by_its_keys :: proc(t: ^testing.T) {
	h: Table_Harness
	h.state.focus = identity("large")
	state := Data_Table_State{active_row = -1}
	options := Data_Table_Options{chosen_is_active = true}
	// The first frame puts the table in the focus order; no row is chosen,
	// and the frame chooses none.
	result, _ := table_frame(&h, &state, 10, nil, options)
	testing.expect(t, !result.selection_changed && state.active_row == -1, "a frame with no key chose a row")
	// A value below -1 is no row either.
	state.active_row = min(int)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect_value(t, state.active_row, -1)

	key_add(&h, display.KEY_DOWN)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, result.selection_changed && state.active_row == 0, "Down with no chosen row chose no first row")

	key_add(&h, display.KEY_UP)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, !result.selection_changed && state.active_row == 0, "Up at the first row moved")

	key_add(&h, display.KEY_PAGE_DOWN)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, result.selection_changed && state.active_row == 4)
	testing.expect_value(t, result.first_row, 1)

	key_add(&h, display.KEY_PAGE_DOWN)
	key_add(&h, display.KEY_PAGE_DOWN)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect_value(t, state.active_row, 9)
	testing.expect_value(t, result.first_row, 6)

	key_add(&h, display.KEY_DOWN)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, !result.selection_changed && state.active_row == 9, "Down at the last row moved")

	key_add(&h, display.KEY_PAGE_UP)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, result.selection_changed && state.active_row == 5)

	key_add(&h, display.KEY_HOME)
	result, _ = table_frame(&h, &state, 10, nil, options)
	testing.expect(t, result.selection_changed && state.active_row == 0 && result.first_row == 0)
}

// Structural, data, text-area, and overlay widgets for modus:interface
// (src/md/features/rich_widgets.md): draggable split-pane divider, sortable
// column-resizable multi-select data table, expandable tree view, multi-line
// text input, hover tooltip, and modal dialog.
// Every widget resolves colors from theme_current(frame) with zero heap allocation.
package interface

import "modus:contract/accessibility"
import "modus:contract/draw_record"
import "modus:contract/text_encoding"
import "modus:display"
import "modus:graphics"
import "modus:text_model"

// Plan value: ratio bounds matching modus:layout.split_pane (10% .. 90% of 10 000).
SPLIT_RATIO_MIN :: 1_000
SPLIT_RATIO_MAX :: 9_000
SPLIT_RATIO_WHOLE :: 10_000
SPLIT_RATIO_DEFAULT :: 5_000

// Orientation of a split_pane_divider.
Split_Orientation :: enum u8 {
	Horizontal = 0, // Left and right panes separated by a vertical divider.
	Vertical   = 1, // Top and bottom panes separated by a horizontal divider.
}

// Caller-owned drag state for split_pane_divider.
Split_Drag_State :: struct {
	dragging:       bool,
	start_pointer:  int,
	start_ratio:    i32,
	last_click_ms:  u64,
}

// Sort direction of a data_table column.
Table_Sort_Order :: enum u8 {
	None       = 0,
	Ascending  = 1,
	Descending = 2,
}

// Plan value: column and row geometry constants for data_table and tree_view.
DATA_TABLE_MAX_COLUMNS :: 16
DATA_TABLE_HEADER_HEIGHT :: 26
DATA_TABLE_ROW_HEIGHT :: 24
DATA_TABLE_MIN_COL_WIDTH :: 44
DATA_TABLE_RESIZE_HIT :: 6

TREE_ROW_HEIGHT :: 24
TREE_INDENT_PX :: 16

// Caller-owned state for data_table (sort, scroll, column resize, multi-select anchor).
Data_Table_State :: struct {
	sort_column:      int,
	sort_order:       Table_Sort_Order,
	scroll_row:       int,
	active_row:       int,
	anchor_row:       int,
	resizing_col:     int, // -1 when not dragging a column boundary.
	resize_start_x:   int,
	resize_start_w:   int,
	resize_init_done: bool,
}

// Column definition for data_table. widths[i] is updated live during resize drags.
Data_Table_Column :: struct {
	title:     string,
	min_width: int,
	alignment: Alignment,
	sortable:  bool,
}

// What a data_table shows beside its cells. The zero value is a table
// whose caller gives the cells of each row and a selection of its own.
Data_Table_Options :: struct {
	// The row of cells_flat[0]. A caller of many rows gives the cells of
	// the rows in view only, from data_table_view_first_row for
	// data_table_visible_rows rows (and one more for a part row), so a
	// frame costs the rows on the screen. A row with no cells draws none.
	cells_first_row:         int,
	// One chosen row: the active row is filled as chosen, also without the
	// focus, and selected_rows is not read. The active row -1 is no chosen
	// row; a key or a press chooses one. selection_changed says that the
	// active row moved.
	chosen_is_active:        bool,
	// The table draws no text in these columns: the caller draws each
	// cell, in data_table_cell of the result, after the call.
	columns_drawn_by_caller: bit_set[0 ..< DATA_TABLE_MAX_COLUMNS],
	name:                    string, // The accessible name of the table.
	// The accessible name of each row given, from cells_first_row: a
	// caller that draws a cell itself names the row with its text.
	row_names:               []string,
}

// Outcome of one data_table frame.
Data_Table_Result :: struct {
	sort_changed:      bool,
	selection_changed: bool,
	width_changed:     bool,
	activated_row:     int, // >= 0 on Enter or double-click on a row, else -1.
	// The places of the frame, for a caller that draws cells itself
	// (data_table_cell).
	body:              Area, // The rows, under the header, left of the scroll bar.
	first_row:         int, // The row at the top of the body after the input of this frame.
	visible_rows:      int, // The whole rows that the body holds.
	column_count:      int,
	column_x:          [DATA_TABLE_MAX_COLUMNS]int,
	column_width:      [DATA_TABLE_MAX_COLUMNS]int,
}

// One visible row of tree_view supplied by the caller.
Tree_Row :: struct {
	id:           u32,
	label:        string,
	detail:       string, // Optional dim text on the right (e.g. file size or count).
	depth:        int,
	has_children: bool,
	expanded:     bool,
}

// Caller-owned scroll and selection state for tree_view.
Tree_View_State :: struct {
	scroll_row: int,
	selected:   int,
}

// Outcome of one tree_view frame.
Tree_View_Result :: struct {
	selection_changed: bool,
	toggle_index:      int, // >= 0 when the user clicked a chevron or pressed Left/Right to toggle.
	activated_index:   int, // >= 0 on Enter or click on a leaf row.
}

// The state of a multi-line text input (text_area): its text, the display
// rows of the text, and the view. The zero value is an empty text with no
// growth past the inline tier of text_model (text_area_init).
Text_Area_State :: struct {
	text:            text_model.Text, // The text and its caret: text_area_text reads it, text_area_set replaces it.
	layout:          text_model.Layout, // The display rows of the text: computed after a change, never in a frame.
	top_row:         int, // The first display row in the view.
	text_changed:    bool, // The text changed since its rows were computed: the next use computes them.
	dragging:        bool, // A press in the text holds the button: a move of the pointer extends the selection.
	cut_removed:     bool, // A cut removed the selection after the last frame: the next frame says changed.
	caret_character: int, // The caret as a count of characters, for the semantic tree: counted when the caret moves.
}

// Modal dialog outcome returned by modal_dialog_end.
Modal_Dialog_Result :: struct {
	closed:    bool, // Escape, close button, or scrim click.
	confirmed: bool, // Primary action button pressed.
	cancelled: bool, // Secondary cancel button pressed.
}

// split_pane_divider handles pointer drag, double-click 50/50 reset, and
// keyboard arrow stepping for a divider placed by modus:layout.split_pane.
// room is the total pixel span along orientation (excluding divider thickness).
split_pane_divider :: proc "contextless" (
	frame: ^Frame,
	divider: Area,
	element: Element_Identity,
	orientation: Split_Orientation,
	ratio: ^i32,
	room: int,
	state: ^Split_Drag_State,
) -> (result: Element_Result) {
	if frame == nil || ratio == nil || state == nil || divider.width <= 0 || divider.height <= 0 {
		return
	}
	ratio^ = clamp(ratio^, SPLIT_RATIO_MIN, SPLIT_RATIO_MAX)
	before := ratio^
	result = element_interact(frame, element, divider, .Button)
	hovered := result.under_pointer

	// Keyboard adjustment (5% per arrow press).
	if result.focused {
		for &key in frame.input.keys[:frame.input.key_count] {
			if key.taken {
				continue
			}
			switch key.code {
			case display.KEY_LEFT:
				if orientation == .Horizontal {
					ratio^ = clamp(ratio^ - 500, SPLIT_RATIO_MIN, SPLIT_RATIO_MAX)
					key.taken = true
				}
			case display.KEY_RIGHT:
				if orientation == .Horizontal {
					ratio^ = clamp(ratio^ + 500, SPLIT_RATIO_MIN, SPLIT_RATIO_MAX)
					key.taken = true
				}
			case display.KEY_UP:
				if orientation == .Vertical {
					ratio^ = clamp(ratio^ - 500, SPLIT_RATIO_MIN, SPLIT_RATIO_MAX)
					key.taken = true
				}
			case display.KEY_DOWN:
				if orientation == .Vertical {
					ratio^ = clamp(ratio^ + 500, SPLIT_RATIO_MIN, SPLIT_RATIO_MAX)
					key.taken = true
				}
			case display.KEY_HOME:
				ratio^ = SPLIT_RATIO_DEFAULT
				key.taken = true
			}
		}
	}

	pos := orientation == .Horizontal ? frame.input.pointer_x : frame.input.pointer_y
	if hovered && frame.input.pressed {
		// Double-click resets split to 50/50.
		if frame.time > 0 && state.last_click_ms > 0 && frame.time - state.last_click_ms <= 360 {
			ratio^ = SPLIT_RATIO_DEFAULT
			state.dragging = false
			state.last_click_ms = 0
		} else {
			state.dragging = true
			state.start_pointer = pos
			state.start_ratio = ratio^
			state.last_click_ms = frame.time
		}
	}
	if state.dragging {
		if !frame.input.button_held {
			state.dragging = false
		} else if room > 0 {
			delta := pos - state.start_pointer
			moved := i64(state.start_ratio) + i64(delta) * SPLIT_RATIO_WHOLE / i64(room)
			ratio^ = i32(clamp(moved, i64(SPLIT_RATIO_MIN), i64(SPLIT_RATIO_MAX)))
		}
	}

	table := frame.table
	theme := theme_current(frame)
	el := u32(element)
	active := state.dragging || hovered || result.focused
	bg := state.dragging ? theme.chosen : (hovered ? theme.track : theme.card_bottom)
	draw_rectangle(table, divider.x, divider.y, divider.width, divider.height, bg, el)

	// Center hairline + 3 machined grip dots.
	dot_col := state.dragging ? theme.text_on_chosen : (active ? theme.accent : theme.border_strong)
	if orientation == .Horizontal {
		cx := divider.x + divider.width / 2
		cy := divider.y + divider.height / 2
		draw_rectangle(table, cx, divider.y, 1, divider.height, active ? theme.accent : theme.divider, el)
		for offset in ([3]int{-8, 0, 8}) {
			draw_rectangle(table, cx - 1, cy + offset - 1, 3, 2, dot_col, el)
		}
	} else {
		cx := divider.x + divider.width / 2
		cy := divider.y + divider.height / 2
		draw_rectangle(table, divider.x, cy, divider.width, 1, active ? theme.accent : theme.divider, el)
		for offset in ([3]int{-8, 0, 8}) {
			draw_rectangle(table, cx + offset - 1, cy - 1, 2, 3, dot_col, el)
		}
	}
	result.changed = ratio^ != before
	if result.focus_ring_shown {
		draw_focus_ring(table, divider, el)
	}
	return
}

// data_table_visible_rows gives the whole rows that the body of a table
// of this area holds: a caller that gives the cells of the rows in view
// only gives this count, and one more for the row that the body cuts.
data_table_visible_rows :: proc "contextless" (area: Area) -> int {
	return max((area.height - DATA_TABLE_HEADER_HEIGHT - 2) / DATA_TABLE_ROW_HEIGHT, 1)
}

// data_table_cell gives the box of the text of a cell that a frame of the
// table drew: the cell of a row in view, inside its padding. ok is false
// for a row out of view and a column past the columns of the table.
data_table_cell :: proc "contextless" (result: Data_Table_Result, row, column: int) -> (cell: Area, ok: bool) {
	if column < 0 || column >= result.column_count || row < result.first_row || row > result.first_row + result.visible_rows {
		return {}, false
	}
	y := result.body.y + (row - result.first_row) * DATA_TABLE_ROW_HEIGHT
	return {result.column_x[column] + 6, y, max(result.column_width[column] - 12, 0), DATA_TABLE_ROW_HEIGHT}, true
}

// data_table renders a reusable interactive table with clickable sortable
// column headers, draggable column-width dividers, single or multi-row
// selection (Ctrl+Click toggles, Shift+Click extends range), keyboard
// navigation, and an integrated vertical scroll bar.
// cells_flat holds row_count * len(columns) strings in row-major order.
data_table :: proc "contextless" (
	frame: ^Frame,
	area: Area,
	element: Element_Identity,
	columns: []Data_Table_Column,
	col_widths: []int,
	row_count: int,
	cells_flat: []string,
	selected_rows: []bool,
	state: ^Data_Table_State,
	multi_select := true,
	options: Data_Table_Options = {},
) -> (result: Data_Table_Result) {
	result.activated_row = -1
	col_n := min(len(columns), min(len(col_widths), DATA_TABLE_MAX_COLUMNS))
	if frame == nil || state == nil || col_n <= 0 || area.width <= 0 || area.height <= DATA_TABLE_HEADER_HEIGHT {
		return
	}
	if !state.resize_init_done {
		state.resizing_col = -1
		state.resize_init_done = true
	}

	table := frame.table
	theme := theme_current(frame)
	el := u32(element)
	body_h := max(area.height - DATA_TABLE_HEADER_HEIGHT - 2, 0)
	visible_rows := data_table_visible_rows(area)
	// A table of one chosen row reads no selection of its caller.
	selected_rows := options.chosen_is_active ? nil : selected_rows
	needs_scroll := row_count > visible_rows
	sb_w := needs_scroll ? SCROLL_BAR_THICKNESS : 0
	content_w := max(area.width - 2 - sb_w, 0)

	// A table of one chosen row can have no chosen row: the active row -1.
	least_active := options.chosen_is_active ? -1 : 0
	if row_count > 0 {
		state.active_row = clamp(state.active_row, least_active, row_count - 1)
		state.anchor_row = clamp(state.anchor_row, 0, row_count - 1)
	} else {
		state.active_row = least_active
		state.anchor_row = 0
	}
	max_scroll := max(row_count - visible_rows, 0)
	state.scroll_row = clamp(state.scroll_row, 0, max_scroll)
	active_before := state.active_row

	table_states := accessibility.Element_States{.Focusable}
	if frame.state.focus == element {
		table_states += {.Focused}
	}
	draw_element_push(table, area, el, .Table, {states = table_states, actions = {.Focus}, name = options.name, row_count = u32(row_count), column_count = u32(col_n)})
	defer draw_element_pop(table)

	// Outer frame.
	draw_rectangle(table, area.x, area.y, area.width, area.height, theme.recess, el)
	draw_outline(table, area.x, area.y, area.width, area.height, 1, theme.border, el)

	// Column resize dragging (continuing an active drag).
	if state.resizing_col >= 0 && state.resizing_col < col_n {
		if !frame.input.button_held {
			state.resizing_col = -1
		} else {
			min_w := max(columns[state.resizing_col].min_width, DATA_TABLE_MIN_COL_WIDTH)
			new_w := clamp(state.resize_start_w + (frame.input.pointer_x - state.resize_start_x), min_w, max(content_w - 32, min_w))
			if new_w != col_widths[state.resizing_col] {
				col_widths[state.resizing_col] = new_w
				result.width_changed = true
			}
		}
	}

	// Draw header strip and handle column sort clicks / resize divider grabs.
	header_area := Area{area.x + 1, area.y + 1, content_w, DATA_TABLE_HEADER_HEIGHT}
	draw_vertical_gradient(table, header_area.x, header_area.y, header_area.width, header_area.height, theme.card_top, theme.card_bottom, el)
	draw_rectangle(table, header_area.x, header_area.y + header_area.height - 1, header_area.width, 1, theme.divider, el)

	col_x: [DATA_TABLE_MAX_COLUMNS]int
	col_w: [DATA_TABLE_MAX_COLUMNS]int
	cx := header_area.x
	for c in 0 ..< col_n {
		w := max(col_widths[c], max(columns[c].min_width, DATA_TABLE_MIN_COL_WIDTH))
		if c == col_n - 1 && cx + w < header_area.x + content_w {
			w = header_area.x + content_w - cx
		}
		col_x[c] = cx
		col_w[c] = w
		cx += w
	}

	draw_clip_push(table, header_area.x, header_area.y, header_area.width, header_area.height)
	for c in 0 ..< col_n {
		cell := Area{col_x[c], header_area.y, col_w[c], header_area.height}
		div_area := Area{cell.x + cell.width - DATA_TABLE_RESIZE_HIT / 2, header_area.y, DATA_TABLE_RESIZE_HIT, header_area.height}
		div_hot := c < col_n - 1 && frame.input.pointer_known && area_contains(div_area, frame.input.pointer_x, frame.input.pointer_y)
		if div_hot && frame.input.pressed {
			state.resizing_col = c
			state.resize_start_x = frame.input.pointer_x
			state.resize_start_w = col_widths[c]
			frame.input.pressed = false
		}
		col_hot := !div_hot && state.resizing_col < 0 && columns[c].sortable && frame.input.pointer_known && area_contains(cell, frame.input.pointer_x, frame.input.pointer_y)
		if col_hot && frame.input.pressed {
			if state.sort_column == c {
				switch state.sort_order {
				case .None:
					state.sort_order = .Ascending
				case .Ascending:
					state.sort_order = .Descending
				case .Descending:
					state.sort_order = .Ascending
				}
			} else {
				state.sort_column = c
				state.sort_order = .Ascending
			}
			result.sort_changed = true
			frame.input.pressed = false
		}
		if col_hot {
			draw_rectangle(table, cell.x, cell.y, cell.width, cell.height - 1, theme.track, el)
		}
		sorted_here := state.sort_column == c && state.sort_order != .None
		sort_room := sorted_here ? 14 : 0
		shown := text_fit(table, FONT_INTERFACE_BOLD, columns[c].title, max(cell.width - 12 - sort_room, 0))
		title_col := sorted_here ? theme.accent : (col_hot ? theme.text_strong : theme.text_dim)
		draw_text(table, cell.x + 6, cell.y + (cell.height - LINE) / 2, shown, title_col, FONT_INTERFACE_BOLD, el)
		if sorted_here {
			mark_x := cell.x + cell.width - 12
			mark_y := cell.y + cell.height / 2
			if state.sort_order == .Ascending {
				draw_line(table, mark_x - 3, mark_y + 2, mark_x, mark_y - 2, 1, theme.accent, el)
				draw_line(table, mark_x, mark_y - 2, mark_x + 3, mark_y + 2, 1, theme.accent, el)
			} else {
				draw_line(table, mark_x - 3, mark_y - 2, mark_x, mark_y + 2, 1, theme.accent, el)
				draw_line(table, mark_x, mark_y + 2, mark_x + 3, mark_y - 2, 1, theme.accent, el)
			}
		}
		if c < col_n - 1 {
			draw_rectangle(table, cell.x + cell.width - 1, cell.y + 4, 1, cell.height - 8, (div_hot || state.resizing_col == c) ? theme.accent : theme.divider, el)
		}
	}
	draw_clip_pop(table)

	// Body area interaction & keyboard navigation.
	body_area := Area{area.x + 1, header_area.y + header_area.height, content_w, body_h}
	interact := element_interact(frame, element, body_area, .List)
	if interact.under_pointer && frame.input.wheel != 0 && max_scroll > 0 {
		state.scroll_row = clamp(state.scroll_row + (frame.input.wheel > 0 ? 1 : -1), 0, max_scroll)
		frame.input.wheel = 0
	}
	if interact.focused && row_count > 0 {
		for &key in frame.input.keys[:frame.input.key_count] {
			if key.taken {
				continue
			}
			prev := state.active_row
			switch key.code {
			case display.KEY_UP:
				state.active_row = max(state.active_row - 1, 0)
				key.taken = true
			case display.KEY_DOWN:
				state.active_row = min(state.active_row + 1, row_count - 1)
				key.taken = true
			case display.KEY_HOME:
				state.active_row = 0
				key.taken = true
			case display.KEY_END:
				state.active_row = row_count - 1
				key.taken = true
			case display.KEY_PAGE_UP:
				state.active_row = max(state.active_row - visible_rows, 0)
				key.taken = true
			case display.KEY_PAGE_DOWN:
				state.active_row = min(state.active_row + visible_rows, row_count - 1)
				key.taken = true
			case display.KEY_ENTER:
				result.activated_row = state.active_row
				key.taken = true
			case display.KEY_SPACE:
				if multi_select && state.active_row < len(selected_rows) {
					selected_rows[state.active_row] = !selected_rows[state.active_row]
					result.selection_changed = true
					key.taken = true
				}
			}
			if state.active_row != prev {
				if state.active_row < state.scroll_row {
					state.scroll_row = state.active_row
				} else if state.active_row >= state.scroll_row + visible_rows {
					state.scroll_row = state.active_row - visible_rows + 1
				}
				if len(selected_rows) > 0 && key.modifiers & display.MODIFIER_CONTROL == 0 {
					for i in 0 ..< min(row_count, len(selected_rows)) {
						selected_rows[i] = false
					}
					if multi_select && key.modifiers & display.MODIFIER_SHIFT != 0 {
						lo := min(state.anchor_row, state.active_row)
						hi := max(state.anchor_row, state.active_row)
						for i in lo ..= min(hi, len(selected_rows) - 1) {
							selected_rows[i] = true
						}
					} else if state.active_row < len(selected_rows) {
						selected_rows[state.active_row] = true
						state.anchor_row = state.active_row
					}
					result.selection_changed = true
				}
			}
		}
	}

	// Render visible rows clipped to body_area.
	draw_clip_push(table, body_area.x, body_area.y, body_area.width, body_area.height)
	for r in 0 ..< visible_rows + 1 {
		row_idx := state.scroll_row + r
		if row_idx >= row_count {
			break
		}
		ry := body_area.y + r * DATA_TABLE_ROW_HEIGHT
		row_area := Area{body_area.x, ry, body_area.width, DATA_TABLE_ROW_HEIGHT}
		row_hot := frame.input.pointer_known && area_contains(body_area, frame.input.pointer_x, frame.input.pointer_y) && area_contains(row_area, frame.input.pointer_x, frame.input.pointer_y)
		if row_hot && frame.input.pressed {
			state.active_row = row_idx
			if len(selected_rows) > 0 && row_idx < len(selected_rows) {
				if multi_select {
					selected_rows[row_idx] = !selected_rows[row_idx]
					state.anchor_row = row_idx
				} else {
					for i in 0 ..< min(row_count, len(selected_rows)) {
						selected_rows[i] = false
					}
					selected_rows[row_idx] = true
					state.anchor_row = row_idx
				}
				result.selection_changed = true
			}
		}
		is_sel := options.chosen_is_active ? row_idx == state.active_row : row_idx < len(selected_rows) && selected_rows[row_idx]
		is_active := row_idx == state.active_row
		row_name := ""
		if name_index := row_idx - options.cells_first_row; name_index >= 0 && name_index < len(options.row_names) {
			row_name = options.row_names[name_index]
		}
		row_id := u32(identity_with(element, row_idx))
		draw_element_push(table, row_area, row_id, .Row, {
			states    = is_sel ? {.Selected} : {},
			actions   = {.Select},
			name      = row_name,
			row_index = u32(row_idx + 1),
		})
		if is_sel {
			draw_rectangle(table, row_area.x, row_area.y, row_area.width, row_area.height, theme.chosen, el)
		} else if row_hot {
			draw_rectangle(table, row_area.x, row_area.y, row_area.width, row_area.height, theme.track, el)
		} else if row_idx % 2 == 1 {
			draw_rectangle(table, row_area.x, row_area.y, row_area.width, row_area.height, theme.card_bottom, el)
		}
		if is_active && interact.focused {
			draw_rectangle(table, row_area.x, row_area.y + 2, 3, row_area.height - 4, is_sel ? theme.text_on_chosen : theme.accent, el)
		}
		text_col := is_sel ? theme.text_on_chosen : (row_hot ? theme.text_strong : theme.text)
		for c in 0 ..< col_n {
			if c in options.columns_drawn_by_caller {
				continue
			}
			cell_idx := (row_idx - options.cells_first_row) * len(columns) + c
			if row_idx < options.cells_first_row || cell_idx >= len(cells_flat) {
				break
			}
			val := cells_flat[cell_idx]
			cell_box := Area{col_x[c] + 6, ry, max(col_w[c] - 12, 0), DATA_TABLE_ROW_HEIGHT}
			shown := text_fit(table, {}, val, cell_box.width)
			ty := ry + (DATA_TABLE_ROW_HEIGHT - LINE) / 2
			switch columns[c].alignment {
			case .Left:
				draw_text(table, cell_box.x, ty, shown, text_col, {}, el)
			case .Right:
				draw_text_right(table, cell_box.x + cell_box.width, ty, shown, text_col, {}, el)
			}
		}
		draw_element_pop(table)
	}
	draw_clip_pop(table)

	if needs_scroll {
		sb_area := Area{area.x + area.width - 1 - sb_w, body_area.y, sb_w, body_area.height}
		sb := scroll_bar(frame, sb_area, identity_in(element, "scroll"), .Vertical, {total = row_count, visible = visible_rows, first = state.scroll_row})
		if sb.changed {
			state.scroll_row = clamp(sb.first, 0, max_scroll)
		}
	}
	if interact.focus_ring_shown {
		draw_focus_ring(table, area, el)
	}
	if options.chosen_is_active && row_count > 0 && state.active_row != active_before {
		result.selection_changed = true
	}
	result.body = body_area
	result.first_row = state.scroll_row
	result.visible_rows = visible_rows
	result.column_count = col_n
	for c in 0 ..< col_n {
		result.column_x[c] = col_x[c]
		result.column_width[c] = col_w[c]
	}
	return result
}

// tree_view renders a hierarchical expandable tree over caller-owned flat
// visible rows with indent guide rails, clickable chevrons, and Left/Right/Up/
// Down keyboard navigation.
tree_view :: proc "contextless" (
	frame: ^Frame,
	area: Area,
	element: Element_Identity,
	rows: []Tree_Row,
	state: ^Tree_View_State,
) -> (result: Tree_View_Result) {
	result.toggle_index = -1
	result.activated_index = -1
	if frame == nil || state == nil || area.width <= 0 || area.height <= 0 {
		return
	}
	table := frame.table
	theme := theme_current(frame)
	el := u32(element)
	n := len(rows)

	inner_h := max(area.height - 2, 0)
	visible_rows := max(inner_h / TREE_ROW_HEIGHT, 1)
	needs_scroll := n > visible_rows
	sb_w := needs_scroll ? SCROLL_BAR_THICKNESS : 0
	content_w := max(area.width - 2 - sb_w, 0)
	max_scroll := max(n - visible_rows, 0)
	state.scroll_row = clamp(state.scroll_row, 0, max_scroll)
	if n > 0 {
		state.selected = clamp(state.selected, 0, n - 1)
	} else {
		state.selected = 0
	}

	draw_rectangle(table, area.x, area.y, area.width, area.height, theme.recess, el)
	draw_outline(table, area.x, area.y, area.width, area.height, 1, theme.border, el)

	body := Area{area.x + 1, area.y + 1, content_w, inner_h}
	interact := element_interact(frame, element, body, .List)
	if interact.under_pointer && frame.input.wheel != 0 && max_scroll > 0 {
		state.scroll_row = clamp(state.scroll_row + (frame.input.wheel > 0 ? 1 : -1), 0, max_scroll)
		frame.input.wheel = 0
	}

	if interact.focused && n > 0 {
		for &key in frame.input.keys[:frame.input.key_count] {
			if key.taken {
				continue
			}
			prev := state.selected
			switch key.code {
			case display.KEY_UP:
				state.selected = max(state.selected - 1, 0)
				key.taken = true
			case display.KEY_DOWN:
				state.selected = min(state.selected + 1, n - 1)
				key.taken = true
			case display.KEY_HOME:
				state.selected = 0
				key.taken = true
			case display.KEY_END:
				state.selected = n - 1
				key.taken = true
			case display.KEY_RIGHT:
				cur := rows[state.selected]
				if cur.has_children && !cur.expanded {
					result.toggle_index = state.selected
				} else if cur.has_children && state.selected + 1 < n && rows[state.selected + 1].depth > cur.depth {
					state.selected += 1
				}
				key.taken = true
			case display.KEY_LEFT:
				cur := rows[state.selected]
				if cur.has_children && cur.expanded {
					result.toggle_index = state.selected
				} else if cur.depth > 0 {
					for p := state.selected - 1; p >= 0; p -= 1 {
						if rows[p].depth < cur.depth {
							state.selected = p
							break
						}
					}
				}
				key.taken = true
			case display.KEY_ENTER, display.KEY_SPACE:
				if rows[state.selected].has_children {
					result.toggle_index = state.selected
				} else {
					result.activated_index = state.selected
				}
				key.taken = true
			}
			if state.selected != prev {
				result.selection_changed = true
				if state.selected < state.scroll_row {
					state.scroll_row = state.selected
				} else if state.selected >= state.scroll_row + visible_rows {
					state.scroll_row = state.selected - visible_rows + 1
				}
			}
		}
	}

	draw_clip_push(table, body.x, body.y, body.width, body.height)
	for r in 0 ..< visible_rows + 1 {
		idx := state.scroll_row + r
		if idx >= n {
			break
		}
		row := rows[idx]
		ry := body.y + r * TREE_ROW_HEIGHT
		row_area := Area{body.x, ry, body.width, TREE_ROW_HEIGHT}
		row_hot := frame.input.pointer_known && area_contains(body, frame.input.pointer_x, frame.input.pointer_y) && area_contains(row_area, frame.input.pointer_x, frame.input.pointer_y)
		indent_x := body.x + 8 + max(row.depth, 0) * TREE_INDENT_PX
		chev_area := Area{indent_x - 2, ry, 18, TREE_ROW_HEIGHT}

		if row_hot && frame.input.pressed {
			if state.selected != idx {
				state.selected = idx
				result.selection_changed = true
			}
			if row.has_children && area_contains(chev_area, frame.input.pointer_x, frame.input.pointer_y) {
				result.toggle_index = idx
			} else if row.has_children {
				result.toggle_index = idx
			} else {
				result.activated_index = idx
			}
		}

		is_sel := idx == state.selected
		if is_sel {
			draw_rectangle(table, row_area.x, row_area.y, row_area.width, row_area.height, theme.chosen, el)
		} else if row_hot {
			draw_rectangle(table, row_area.x, row_area.y, row_area.width, row_area.height, theme.track, el)
		}

		// Vertical indent guide lines.
		for d in 0 ..< max(row.depth, 0) {
			gx := body.x + 14 + d * TREE_INDENT_PX
			draw_rectangle(table, gx, ry, 1, TREE_ROW_HEIGHT, is_sel ? graphics.shade(theme.chosen, 130) : theme.divider, el)
		}

		if row.has_children {
			cx := indent_x + 6
			cy := ry + TREE_ROW_HEIGHT / 2
			cc := is_sel ? theme.text_on_chosen : theme.accent
			if row.expanded {
				draw_line(table, cx - 3, cy - 2, cx, cy + 2, 1, cc, el)
				draw_line(table, cx, cy + 2, cx + 3, cy - 2, 1, cc, el)
			} else {
				draw_line(table, cx - 2, cy - 3, cx + 2, cy, 1, cc, el)
				draw_line(table, cx + 2, cy, cx - 2, cy + 3, 1, cc, el)
			}
		}

		detail_room := 0
		if row.detail != "" {
			detail_room = text_measured_width(table, FONT_CAPTION, row.detail) + 10
			draw_text_right(table, body.x + body.width - 8, ry + (TREE_ROW_HEIGHT - LINE) / 2 + 1, row.detail, is_sel ? theme.text_on_chosen : theme.text_dim, FONT_CAPTION, el)
		}
		label_x := indent_x + 18
		font := row.has_children ? FONT_INTERFACE_BOLD : FONT_INTERFACE
		shown := text_fit(table, font, row.label, max(body.x + body.width - label_x - detail_room - 6, 0))
		col := is_sel ? theme.text_on_chosen : (row_hot ? theme.text_strong : theme.text)
		draw_text(table, label_x, ry + (TREE_ROW_HEIGHT - LINE) / 2, shown, col, font, el)
	}
	draw_clip_pop(table)

	if needs_scroll {
		sb_area := Area{area.x + area.width - 1 - sb_w, body.y, sb_w, body.height}
		sb := scroll_bar(frame, sb_area, identity_in(element, "scroll"), .Vertical, {total = n, visible = visible_rows, first = state.scroll_row})
		if sb.changed {
			state.scroll_row = clamp(sb.first, 0, max_scroll)
		}
	}
	if interact.focus_ring_shown {
		draw_focus_ring(table, area, el)
	}
	return result
}

// text_area_init empties a multi-line text input and gives its slower
// tier: a growth of its bytes and one of its rows, each over its own
// memory (an arena and system.arena_grow). Past the inline tier of
// text_model, the text goes on in that memory; each move counts in
// tier_moves of the text and of the layout. Give both growths, or neither:
// rows with no growth stop at the rows of a text of the inline tier. The
// zero value of the state has no growth.
text_area_init :: proc "contextless" (state: ^Text_Area_State, text_grow: text_model.Buffer_Grow, text_grow_data: rawptr, row_grow: text_model.Row_Grow, row_grow_data: rawptr) {
	text_model.text_init_buffer(&state.text, nil, text_grow, text_grow_data)
	text_model.layout_init_buffer(&state.layout, nil, row_grow, row_grow_data)
	state.top_row = 0
	state.text_changed = true
	state.dragging = false
	state.cut_removed = false
	state.caret_character = 0
}

// text_area_set makes the text of a multi-line text input the bytes
// given, with the caret at its end. Bytes that are not a text of text_model (UTF-8 with no
// control character but the line end and the tab) are refused, and so is a
// text past the capacity: the text then stays as it was.
text_area_set :: proc "contextless" (state: ^Text_Area_State, bytes: []u8) -> text_model.Edit_Problem {
	if problem := text_model.text_replace_whole(&state.text, bytes); problem != .None {
		return problem
	}
	end := text_model.text_length(&state.text)
	text_model.selection_set(&state.text, end, end)
	state.text_changed = true
	state.caret_character = text_area_characters_before(&state.text, end)
	return .None
}

// text_area_text gives the whole text of a multi-line text input as one
// slice. It moves the gap of the text to its end, a copy of the bytes
// after the caret: read it after a frame whose result says changed, not in each
// frame. The slice is valid until the next change of the text.
text_area_text :: proc "contextless" (state: ^Text_Area_State) -> string {
	return string(text_model.text_bytes(&state.text))
}

// text_area_cut_sent removes the selection of a cut once its copy went to
// the clipboard (window_frame_end): the copy read the selection, so the
// removal waits for its answer.
text_area_cut_sent :: proc "contextless" (state: ^Text_Area_State) {
	if text_model.selection_delete(&state.text) {
		state.text_changed = true
		state.cut_removed = true
		state.caret_character = text_area_characters_before(&state.text, state.text.caret)
	}
}

// The places of the parts of a multi-line text input for one count of
// lines: the gutter grows with the digits of the last line.
@(private = "file")
Text_Area_Geometry :: struct {
	gutter_width:  int, // 0 with no line numbers.
	text_x:        int, // The left of the first cell of a row.
	text_y:        int, // The top of the first row of the view.
	columns:       int, // The cells of a display row.
	visible_rows:  int, // The rows of the view, at least 1.
	body:          Area, // Where a press places the caret: the area but its outline and its scroll bar.
}

TEXT_AREA_ROW_HEIGHT :: LINE + 4 // A display row: a line of text and room for the caret above and below it.
TEXT_AREA_TEXT_MARGIN :: 6 // From the gutter, or the outline, to the first cell.

@(private = "file")
text_area_geometry :: proc "contextless" (area: Area, line_numbers: bool, line_count: int, advance: int) -> (geometry: Text_Area_Geometry) {
	if line_numbers {
		digits := 1
		for rest := max(line_count, 1); rest >= 10; rest /= 10 {
			digits += 1
		}
		geometry.gutter_width = (digits + 1) * advance
	}
	geometry.body = {area.x + 1, area.y + 1, max(area.width - 2 - SCROLL_BAR_THICKNESS, 0), max(area.height - 2, 0)}
	geometry.text_x = area.x + 1 + geometry.gutter_width + TEXT_AREA_TEXT_MARGIN
	geometry.text_y = area.y + 4
	// The scroll bar keeps its room when the text has no need of it, so a
	// text that grows past the view keeps its rows.
	text_width := area.x + 1 + geometry.body.width - TEXT_AREA_TEXT_MARGIN - geometry.text_x
	geometry.columns = clamp(text_width / advance, text_model.COLUMNS_LEAST, text_model.COLUMNS_LIMIT)
	geometry.visible_rows = max((area.height - 8) / TEXT_AREA_ROW_HEIGHT, 1)
	return
}

// text_area_rows_ready computes the rows of the text when the text or the
// cells of a row changed since the last layout, and gives the geometry of
// the rows. A layout can change the digits of the last line, and so the
// cells of a row: then one more layout follows, and the count of lines
// stays.
@(private = "file")
text_area_rows_ready :: proc "contextless" (state: ^Text_Area_State, area: Area, line_numbers: bool, advance: int) -> Text_Area_Geometry {
	for _ in 0 ..< 2 {
		geometry := text_area_geometry(area, line_numbers, state.layout.line_count, advance)
		if !state.text_changed && state.layout.row_count > 0 && state.layout.columns == geometry.columns {
			return geometry
		}
		// A layout past the rows of the budget keeps the rows that fit:
		// the view shows them, and a key still edits the text.
		_ = text_model.layout_compute(&state.layout, &state.text, geometry.columns, .Word)
		state.text_changed = false
	}
	return text_area_geometry(area, line_numbers, state.layout.line_count, advance)
}

// text_area_characters_before counts the characters before a place, for
// the caret of the semantic tree: the lead bytes, as the text is valid.
@(private = "file")
text_area_characters_before :: proc "contextless" (text: ^text_model.Text, place: int) -> int {
	count := 0
	for at in 0 ..< clamp(place, 0, text_model.text_length(text)) {
		if text_model.byte_at(text, at) & 0xC0 != 0x80 {
			count += 1
		}
	}
	return count
}

// The paste of a frame that text_model.text_paste reads into the gap of
// the text.
@(private = "file")
Text_Area_Paste :: struct {
	window: ^display.Window,
	event:  display.Event,
	read:   bool, // display.paste_read ran: it answered the compositor.
}

@(private = "file")
text_area_paste_read :: proc "contextless" (user_data: rawptr, room: []u8) -> int {
	paste := (^Text_Area_Paste)(user_data)
	paste.read = true
	count, problem := display.paste_read(paste.window, paste.event, room, .Multi_Line)
	if problem != .None {
		return 0
	}
	return count
}

// text_area_place_of_pointer gives the place of the text nearest to a
// point: its row by its height, its place by the cells of the font.
@(private = "file")
text_area_place_of_pointer :: proc "contextless" (state: ^Text_Area_State, geometry: Text_Area_Geometry, advance: int, x, y: int) -> int {
	row_in_view := y < geometry.text_y ? -1 : (y - geometry.text_y) / TEXT_AREA_ROW_HEIGHT
	row := clamp(state.top_row + row_in_view, 0, max(state.layout.row_count - 1, 0))
	column := x < geometry.text_x ? 0 : (x - geometry.text_x + advance / 2) / advance
	return text_model.place_at_column(&state.layout, &state.text, row, column)
}

// text_area_row_draw draws the text of one display row and the selection
// under it. A tab is drawn as the spaces to its stop.
@(private = "file")
text_area_row_draw :: proc "contextless" (table: ^Draw_Table, state: ^Text_Area_State, theme: Widget_Theme, row: int, x, y: int, advance: int, first, last: int, element: u32) {
	text := &state.text
	layout := &state.layout
	start := int(layout.rows[row].start)
	end := text_model.row_bytes_end(layout, text, row)
	from, to := max(first, start), min(last, end)
	if from < to || (from == to && first <= end && last > end) {
		left := x + text_model.column_of(layout, text, row, from) * advance
		right := x + text_model.column_of(layout, text, row, to) * advance
		// A selected line end shows as half a cell after the row.
		if last > end && first <= end && row + 1 < layout.row_count && layout.rows[row + 1].line != layout.rows[row].line {
			right += max(advance / 2, 1)
		}
		draw_rectangle(table, left, y, right - left, LINE, theme.chosen, element)
	}
	// A row holds at most COLUMNS_LIMIT cells, and a cell at most the four
	// bytes of one character or one space of a tab.
	buffer: [4 * text_model.COLUMNS_LIMIT]u8
	count, column, run_column := 0, 0, 0
	run_selected := false
	place := start
	for place < end && count + text_model.TAB_WIDTH <= len(buffer) {
		selected := place >= first && place < last
		if selected != run_selected && count > 0 {
			draw_text(table, x + run_column * advance, y, string(buffer[:count]), run_selected ? theme.text_on_chosen : theme.text_strong, {}, element)
			count = 0
		}
		if count == 0 {
			run_column, run_selected = column, selected
		}
		value := text_model.byte_at(text, place)
		if value == text_model.TAB {
			width := text_model.TAB_WIDTH - column % text_model.TAB_WIDTH
			for _ in 0 ..< width {
				buffer[count] = ' '
				count += 1
			}
			column += width
			place += 1
		} else {
			length := text_model.character_length(text, place)
			for offset in 0 ..< length {
				buffer[count] = text_model.byte_at(text, place + offset)
				count += 1
			}
			column += 1
			place += length
		}
	}
	if count > 0 {
		draw_text(table, x + run_column * advance, y, string(buffer[:count]), run_selected ? theme.text_on_chosen : theme.text_strong, {}, element)
	}
}

// text_area draws a multi-line text input whose state holds the text
// (src/md/features/rich_widgets.md, "The multi-line text input"): rows
// that wrap by word, the caret and the selection by the cells of the
// font, moves by character and by word, copy and cut of the selection, a
// paste of several lines, optional line numbers and a scroll bar. result.changed
// says that the text changed in this frame, or by a cut after the frame
// before. A caller that changes the state between this call and
// window_frame_end loses the copy of a cut.
text_area :: proc "contextless" (
	frame: ^Frame,
	area: Area,
	element: Element_Identity,
	state: ^Text_Area_State,
	placeholder := "",
	line_numbers := true,
	name := "",
) -> (result: Element_Result) {
	if frame == nil || state == nil || area.width <= 0 || area.height <= 0 {
		return
	}
	result = element_interact(frame, element, area, .Text_Input)
	if name != "" {
		element_name(frame, area, name)
	} else if placeholder != "" {
		element_name(frame, area, placeholder)
	}
	table := frame.table
	theme := theme_current(frame)
	el := u32(element)
	text := &state.text
	layout := &state.layout
	advance := max(graphics.cell_advance(font_text_size({})), 1)
	if state.cut_removed {
		result.changed = true
		state.cut_removed = false
	}
	geometry := text_area_rows_ready(state, area, line_numbers, advance)
	moved := false

	if result.focused {
		input := frame.input
		if input.pointer_known {
			if result.under_pointer && input.pressed && area_contains(geometry.body, input.pointer_x, input.pointer_y) {
				place := text_area_place_of_pointer(state, geometry, advance, input.pointer_x, input.pointer_y)
				switch {
				case result.triple_clicked:
					first, last := text_model.line_range_at(text, place)
					text_model.selection_set(text, first, last)
					state.dragging = false
				case result.double_clicked:
					first, last := text_model.word_range_at(text, place)
					text_model.selection_set(text, first, last)
					state.dragging = false
				case:
					text_model.selection_set(text, place, place)
					state.dragging = input.button_held
				}
				moved = true
			} else if state.dragging && input.button_held {
				place := text_area_place_of_pointer(state, geometry, advance, input.pointer_x, input.pointer_y)
				text_model.selection_set(text, text.anchor, place)
				moved = true
			}
		}
		if !input.button_held {
			state.dragging = false
		}

		for &key in input.keys[:input.key_count] {
			if key.taken {
				continue
			}
			control := key.modifiers & display.MODIFIER_CONTROL != 0
			shift := key.modifiers & display.MODIFIER_SHIFT != 0
			alt := key.modifiers & display.MODIFIER_ALT != 0
			motion: Maybe(text_model.Motion)
			edited := false
			switch {
			case key.code == display.KEY_LEFT:
				motion = control ? .Word_Left : .Left
			case key.code == display.KEY_RIGHT:
				motion = control ? .Word_Right : .Right
			case key.code == display.KEY_UP:
				motion = .Up
			case key.code == display.KEY_DOWN:
				motion = .Down
			case key.code == display.KEY_PAGE_UP:
				motion = .Page_Up
			case key.code == display.KEY_PAGE_DOWN:
				motion = .Page_Down
			case key.code == display.KEY_HOME:
				motion = control ? .Text_Start : .Line_Start
			case key.code == display.KEY_END:
				motion = control ? .Text_End : .Line_End
			case key.code == display.KEY_BACKSPACE:
				edited = control ? text_model.text_delete_word_before(text) : text_model.text_delete_before(text)
			case key.code == display.KEY_DELETE:
				edited = control ? text_model.text_delete_word_after(text) : text_model.text_delete_after(text)
			case key.code == display.KEY_ENTER:
				edited = text_model.text_insert_character(text, text_model.LINE_END) == .None
			case key.code == display.KEY_ESCAPE:
				// Escape with no selection is the key of the window.
				if text_model.selection_count(text) == 0 {
					continue
				}
				text.anchor = text.caret
				moved = true
			case control && !alt && (key.character == 'a' || key.character == 'A' || key.character == 0x01):
				text_model.text_select_all(text)
				moved = true
			case !control && !alt && text_encoding.character_in_text(key.character):
				edited = text_model.text_insert_character(text, key.character) == .None
			case:
				continue
			}
			key.taken = true
			if edited {
				state.text_changed = true
				result.changed = true
				moved = true
			}
			if chosen, is_motion := motion.?; is_motion {
				// A move by rows reads the rows of the text as it is now.
				geometry = text_area_rows_ready(state, area, line_numbers, advance)
				text_model.caret_move(text, layout, chosen, shift, geometry.visible_rows)
				moved = true
			}
		}

		// A paste first: a copy in the same frame then reads the text
		// after it, and its slice stays valid to the end of the frame.
		if input.paste.kind == .Pasted && !frame.paste_taken && input.paste_window != nil {
			frame.paste_taken = true
			paste := Text_Area_Paste{window = input.paste_window, event = input.paste}
			wanted := clamp(input.paste.byte_count, 0, display.CLIPBOARD_TEXT_LIMIT)
			if text_model.text_paste(text, wanted, text_area_paste_read, &paste) == .None {
				state.text_changed = true
				result.changed = true
				moved = true
			}
			// A paste refused before its read was not answered yet.
			if !paste.read {
				display.paste_refuse(input.paste_window, input.paste)
			}
		}
		// A copy and a cut give the selection, or nothing: the window then
		// declines the copy. A cut removes the selection only after the
		// copy went (text_area_cut_sent).
		if input.copy_asked && !frame.copy_given && text_model.selection_count(text) > 0 {
			frame.copied, frame.copy_given = text_model.selection_bytes(text), true
			if input.copy_action == .Cut {
				frame.cut_area = state
			}
		}
	}

	geometry = text_area_rows_ready(state, area, line_numbers, advance)
	max_top := max(layout.row_count - geometry.visible_rows, 0)
	if moved {
		caret_row := text_model.row_of(layout, text.caret)
		if caret_row < state.top_row {
			state.top_row = caret_row
		} else if caret_row >= state.top_row + geometry.visible_rows {
			state.top_row = caret_row - geometry.visible_rows + 1
		}
		state.caret_character = text_area_characters_before(text, text.caret)
	}
	if result.under_pointer && frame.input.wheel != 0 && max_top > 0 {
		state.top_row += frame.input.wheel
		frame.input.wheel = 0
	}
	state.top_row = clamp(state.top_row, 0, max_top)

	// The semantic tree takes the start of the text, to its limit: a copy of
	// a bounded size in each frame, whatever the length of the text.
	value: [accessibility.ELEMENT_DETAIL_TEXT_LIMIT]u8
	value_count := min(text_model.text_length(text), len(value))
	for at in 0 ..< value_count {
		value[at] = text_model.byte_at(text, at)
	}
	value_count = text_encoding.complete_characters(value[:value_count])
	states := accessibility.Element_States{.Focusable, .Multiline}
	if result.focused {
		states += {.Focused}
	}
	draw_element_push(table, area, el, .Text_Box, {
		states      = states,
		actions     = {.Focus, .Press, .Insert_Text},
		name        = name,
		placeholder = placeholder,
		value_text  = string(value[:value_count]),
		has_caret   = true,
		caret       = u64(state.caret_character),
	})
	defer draw_element_pop(table)

	draw_rectangle(table, area.x, area.y, area.width, area.height, theme.recess, el)
	draw_outline(table, area.x, area.y, area.width, area.height, 1, result.focused ? theme.accent : (result.under_pointer ? theme.border_strong : theme.border), el)
	if line_numbers {
		draw_rectangle(table, area.x + 1, area.y + 1, geometry.gutter_width, max(area.height - 2, 0), theme.card_bottom, el)
		draw_rectangle(table, area.x + 1 + geometry.gutter_width, area.y + 1, 1, max(area.height - 2, 0), theme.divider, el)
	}

	draw_clip_push(table, geometry.body.x, geometry.body.y, geometry.body.width, geometry.body.height)
	if text_model.text_length(text) == 0 && placeholder != "" && !result.focused {
		room := max(geometry.body.x + geometry.body.width - TEXT_AREA_TEXT_MARGIN - geometry.text_x, 0)
		draw_text(table, geometry.text_x, geometry.text_y + 2, text_fit(table, FONT_INTERFACE, placeholder, room), theme.text_dim, FONT_INTERFACE, el)
	} else {
		first, last := text_model.selection(text)
		if !result.focused {
			first, last = 0, 0
		}
		caret_row := text_model.row_of(layout, text.caret)
		for in_view in 0 ..< geometry.visible_rows + 1 {
			row := state.top_row + in_view
			if row >= layout.row_count {
				break
			}
			y := geometry.text_y + in_view * TEXT_AREA_ROW_HEIGHT
			if line_numbers && text_model.row_first_of_line(layout, row) {
				number: Text_Builder
				text_put_number(&number, u64(layout.rows[row].line) + 1)
				draw_text_right(table, area.x + 1 + geometry.gutter_width - advance / 2, y + 2, text_of(&number), theme.text_dim, {}, el)
			}
			text_area_row_draw(table, state, theme, row, geometry.text_x, y + 2, advance, first, last, el)
			if result.focused && row == caret_row {
				caret_x := geometry.text_x + text_model.column_of(layout, text, row, text.caret) * advance
				draw_rectangle(table, caret_x, y + 1, 2, LINE + 2, theme.accent, el)
			}
		}
	}
	draw_clip_pop(table)

	if layout.row_count > geometry.visible_rows {
		bar_area := Area{area.x + area.width - 1 - SCROLL_BAR_THICKNESS, area.y + 1, SCROLL_BAR_THICKNESS, max(area.height - 2, 0)}
		bar := scroll_bar(frame, bar_area, identity_in(element, "scroll"), .Vertical, {total = layout.row_count, visible = geometry.visible_rows, first = state.top_row})
		if bar.changed {
			state.top_row = clamp(bar.first, 0, max_top)
		}
	}
	if result.focus_ring_shown {
		draw_focus_ring(table, area, el)
	}
	return result
}

// tooltip_draw renders a floating tooltip clamped strictly inside [4, win_w-4]
// x [4, win_h-4], placed below anchor (or above when near the window bottom).
tooltip_draw :: proc "contextless" (frame: ^Frame, anchor: Area, text: string, win_w, win_h: int) {
	if frame == nil || text == "" {
		return
	}
	table := frame.table
	theme := theme_current(frame)
	tw := text_measured_width(table, FONT_CAPTION, text)
	w := min(tw + 16, max(win_w - 8, 40))
	h := 22
	x := anchor.x + (anchor.width - w) / 2
	if win_w > 0 {
		x = clamp(x, 4, max(win_w - 4 - w, 4))
	}
	y := anchor.y + anchor.height + 6
	if win_h > 0 && y + h > win_h - 4 {
		y = max(anchor.y - h - 6, 4)
	}
	el := u32(identity("tooltip"))
	draw_rectangle_with_alpha(table, x + 2, y + 2, w, h, draw_record.with_alpha(graphics.COLOR_BLACK, 120), el)
	draw_rectangle(table, x, y, w, h, theme.card_top, el)
	draw_outline(table, x, y, w, h, 1, theme.accent, el)
	draw_text(table, x + 8, y + 3, text_fit(table, FONT_CAPTION, text, max(w - 16, 0)), theme.text_strong, FONT_CAPTION, el)
}

// modal_dialog draws a dimmed scrim and a centered machined dialog card with a
// title, body text, and Cancel / Confirm buttons. Consumes background pointer
// and Escape events while open^ is true.
modal_dialog :: proc "contextless" (
	frame: ^Frame,
	win_w, win_h: int,
	element: Element_Identity,
	open: ^bool,
	title: string,
	body: string,
	confirm_label := "Confirm",
	cancel_label := "Cancel",
	danger := false,
) -> (result: Modal_Dialog_Result) {
	if frame == nil || open == nil || !open^ || win_w <= 0 || win_h <= 0 {
		return
	}
	table := frame.table
	theme := theme_current(frame)
	el := u32(element)

	card_w := clamp(win_w - 80, 280, 440)
	card_h := 168
	card_area := Area{(win_w - card_w) / 2, (win_h - card_h) / 2, card_w, card_h}

	// Keyboard Escape closes modal immediately.
	for &key in frame.input.keys[:frame.input.key_count] {
		if !key.taken && key.code == display.KEY_ESCAPE {
			open^ = false
			result.closed = true
			key.taken = true
			return
		}
	}

	// Translucent dark scrim across full window.
	draw_rectangle_with_alpha(table, 0, 0, win_w, win_h, draw_record.with_alpha(graphics.COLOR_BLACK, 150), el)

	// Click outside dialog closes modal.
	if frame.input.pressed && frame.input.pointer_known && !area_contains(card_area, frame.input.pointer_x, frame.input.pointer_y) {
		open^ = false
		result.closed = true
		frame.input.pressed = false
		return
	}

	// Dialog card with sharp shadow.
	draw_rectangle_with_alpha(table, card_area.x + 4, card_area.y + 4, card_area.width, card_area.height, draw_record.with_alpha(graphics.COLOR_BLACK, 140), el)
	draw_vertical_gradient(table, card_area.x, card_area.y, card_area.width, card_area.height, theme.card_top, theme.card_bottom, el)
	draw_outline(table, card_area.x, card_area.y, card_area.width, card_area.height, 1, danger ? theme.danger : theme.accent, el)

	// Header strip + close "x".
	draw_rectangle(table, card_area.x + 1, card_area.y + 1, card_area.width - 2, 34, theme.recess, el)
	draw_rectangle(table, card_area.x + 1, card_area.y + 35, card_area.width - 2, 1, theme.divider, el)
	draw_text(table, card_area.x + 14, card_area.y + 10, text_fit(table, FONT_INTERFACE_BOLD, title, max(card_area.width - 56, 0)), danger ? theme.danger : theme.accent, FONT_INTERFACE_BOLD, el)

	close_box := Area{card_area.x + card_area.width - 30, card_area.y + 6, 22, 22}
	if button_styled(frame, close_box, identity_in(element, "close"), "x", .Ghost).activated {
		open^ = false
		result.closed = true
	}

	// Body text wrapped in two simple lines when needed.
	body_w := max(card_area.width - 28, 40)
	line1 := text_fit(table, FONT_INTERFACE, body, body_w)
	draw_text(table, card_area.x + 14, card_area.y + 50, line1, theme.text, FONT_INTERFACE, el)
	if len(line1) < len(body) {
		rest := body[len(line1):]
		for len(rest) > 0 && rest[0] == ' ' {
			rest = rest[1:]
		}
		draw_text(table, card_area.x + 14, card_area.y + 72, text_fit(table, FONT_INTERFACE, rest, body_w), theme.text, FONT_INTERFACE, el)
	}

	// Footer action buttons.
	draw_rectangle(table, card_area.x + 1, card_area.y + card_area.height - 46, card_area.width - 2, 1, theme.divider, el)
	btn_y := card_area.y + card_area.height - 36
	confirm_w := max(text_measured_width(table, FONT_INTERFACE_BOLD, confirm_label) + 24, 88)
	cancel_w := max(text_measured_width(table, FONT_INTERFACE, cancel_label) + 24, 80)
	confirm_box := Area{card_area.x + card_area.width - 14 - confirm_w, btn_y, confirm_w, 26}
	cancel_box := Area{confirm_box.x - 8 - cancel_w, btn_y, cancel_w, 26}

	if button_styled(frame, cancel_box, identity_in(element, "cancel"), cancel_label, .Secondary).activated {
		open^ = false
		result.cancelled = true
	}
	if button_styled(frame, confirm_box, identity_in(element, "confirm"), confirm_label, danger ? .Danger : .Primary).activated {
		open^ = false
		result.confirmed = true
	}
	return result
}

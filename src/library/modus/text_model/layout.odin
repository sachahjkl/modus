package text_model

// The layout of a text in the window: its display rows. A program
// computes it once after each change of the text or of the width of its
// rows, never in a frame; a frame reads only the rows that it shows. A
// line longer than a row goes on more rows, so no text is cut at the edge
// (docs/DESIGN.md, "5. Text").
//
// The font of the cells gives each character one cell, and a tab the
// cells to the next stop. The text is valid UTF-8, so the lead byte of a
// character says that a character starts: the layout decodes nothing.

TAB_WIDTH :: 4 // A tab goes to the next column that is a multiple of it.
// The cells of one display row: the program chooses them in this range.
// A row of at least TAB_WIDTH cells holds any one character, a tab too, so
// each row holds at least one byte.
COLUMNS_LEAST :: TAB_WIDTH
COLUMNS_LIMIT :: 1024

// Inline capacity for display rows matching TEXT_CAPACITY: each row holds at
// least one byte (and an empty text has one row), so a document within the
// 32 KiB inline text tier needs at most TEXT_CAPACITY + 1 rows. Past this
// threshold layout_ensure_capacity moves to external_rows and increments
// tier_moves.
ROW_CAPACITY :: TEXT_CAPACITY + 1

// Where a line that is longer than a row goes on the next row.
Wrap :: enum u8 {
	Character = 0, // At the first character that does not fit: each full row holds its cells.
	Word      = 1, // After the last space or tab of the row, when the row has one: a word stays whole.
}

// Caller-supplied growth callback for the display row array. Returns a slice
// of at least minimum_rows (in place or fresh), or false when the caller's
// budget refuses the growth.
Row_Grow :: #type proc "contextless" (user_data: rawptr, current: []Row, minimum_rows: int) -> (grown: []Row, ok: bool)

// Why a layout is refused. A refused layout keeps the rows that it had
// when the arguments are out of range; Rows_Full stops at the rows that fit.
Layout_Problem :: enum u8 {
	None                 = 0,
	Columns_Out_Of_Range = 1, // The cells of a row are not in COLUMNS_LEAST ..= COLUMNS_LIMIT.
	Wrap_Unknown         = 2, // The wrap names no member of Wrap.
	Rows_Full            = 3, // The text produced more display rows than the row buffer and caller budget hold.
}

// One display row: where it starts in the text, and the line that it
// shows a part of. The first row of a line has the line number in the
// gutter.
Row :: struct {
	start: i32,
	line:  i32, // From 0.
}

Layout :: struct {
	rows:          []Row,             // Active slice of display rows (external_rows or inline_rows[:]).
	inline_rows:   [ROW_CAPACITY]Row, // Inline backing when external_rows is nil.
	external_rows: []Row,
	grow:          Row_Grow,
	grow_data:     rawptr,
	row_count:     int, // At least 1 after layout_compute: an empty text has one empty row.
	line_count:    int,
	columns:       int, // The cells of a row, of the last layout that was not refused.
	wrap:          Wrap,
	tier_moves:    u64, // Visible counter of moves onto or growths of external_rows.
}

// layout_init_buffer attaches a caller-supplied row buffer and optional
// growth callback to layout.
layout_init_buffer :: proc "contextless" (layout: ^Layout, buffer: []Row, grow: Row_Grow = nil, grow_data: rawptr = nil) {
	layout.external_rows = buffer
	layout.rows = len(buffer) > 0 ? buffer : layout.inline_rows[:]
	layout.grow = grow
	layout.grow_data = grow_data
	layout.row_count = 0
	layout.line_count = 0
	layout.tier_moves = 0
}

@(private)
layout_storage :: proc "contextless" (layout: ^Layout) -> []Row {
	if len(layout.external_rows) > 0 {
		return layout.external_rows
	}
	return layout.inline_rows[:]
}

@(private)
layout_ensure_capacity :: proc "contextless" (layout: ^Layout, needed: int, used: int) -> bool {
	if needed < 0 {
		return false
	}
	storage := layout_storage(layout)
	if needed <= len(storage) {
		layout.rows = storage
		return true
	}
	if layout.grow == nil {
		return false
	}
	grown, ok := layout.grow(layout.grow_data, storage, needed)
	if !ok || len(grown) < needed {
		return false
	}
	same_base := len(storage) > 0 && raw_data(grown) == raw_data(storage)
	if !same_base && used > 0 {
		copy(grown[:used], storage[:used])
	}
	layout.external_rows = grown
	layout.rows = grown
	layout.tier_moves += 1
	return true
}

// cell_width gives the cells of a character whose lead byte is value, at
// a column of its row. A continuation byte takes none.
@(private)
cell_width :: proc "contextless" (value: u8, column: int) -> int {
	switch {
	case value & 0xC0 == 0x80:
		return 0
	case value == TAB:
		return TAB_WIDTH - column % TAB_WIDTH
	}
	return 1
}

// layout_compute makes the rows of the whole text, columns cells wide. A
// width or a wrap out of its range is refused, and the rows stay.
layout_compute :: proc "contextless" (layout: ^Layout, text: ^Text, columns: int, wrap: Wrap) -> Layout_Problem {
	if columns < COLUMNS_LEAST || columns > COLUMNS_LIMIT {
		return .Columns_Out_Of_Range
	}
	if wrap != .Character && wrap != .Word {
		return .Wrap_Unknown
	}
	if !layout_ensure_capacity(layout, 1, 0) {
		return .Rows_Full
	}
	layout.columns, layout.wrap = columns, wrap
	layout.rows[0] = {start = 0, line = 0}
	layout.row_count = 1
	column, line := 0, 0
	row_start := 0
	// The place after the last space or tab of the row: a row that wraps
	// by word goes on from there. -1: the row has none.
	word_start := -1
	length := text_length(text)
	for place in 0 ..< length {
		value := byte_at(text, place)
		if value == LINE_END {
			if !layout_ensure_capacity(layout, layout.row_count + 1, layout.row_count) {
				layout.line_count = line + 1
				return .Rows_Full
			}
			line += 1
			layout.rows[layout.row_count] = {start = i32(place + 1), line = i32(line)}
			layout.row_count += 1
			column, row_start, word_start = 0, place + 1, -1
			continue
		}
		width := cell_width(value, column)
		if width > 0 && column + width > columns {
			if !layout_ensure_capacity(layout, layout.row_count + 1, layout.row_count) {
				layout.line_count = line + 1
				return .Rows_Full
			}
			// A space or a tab that does not fit starts the next row
			// itself: the row before it keeps its last word.
			start := place
			if wrap == .Word && value != ' ' && value != TAB && word_start > row_start && word_start < place {
				start = word_start
			}
			layout.rows[layout.row_count] = {start = i32(start), line = i32(line)}
			layout.row_count += 1
			row_start, word_start = start, -1
			// The word that moved takes its cells on the new row again. It
			// took at most columns - 1 cells after the space before it, and
			// this character is not a space or a tab, so it takes one cell
			// and fits after the word.
			column = 0
			for at in start ..< place {
				column += cell_width(byte_at(text, at), column)
			}
			width = cell_width(value, column)
		}
		column += width
		if value == ' ' || value == TAB {
			word_start = place + 1
		}
	}
	layout.line_count = line + 1
	return .None
}

// row_of gives the row that shows a place of the text. A place at the
// start of a row that continues a line is on that row, not at the end of
// the row before.
row_of :: proc "contextless" (layout: ^Layout, place: int) -> int {
	if layout.row_count <= 0 || len(layout.rows) == 0 {
		return 0
	}
	low, high := 0, layout.row_count - 1
	for low < high {
		middle := (low + high + 1) / 2
		if int(layout.rows[middle].start) <= place {
			low = middle
		} else {
			high = middle - 1
		}
	}
	return low
}

// row_first_of_line says if a row is the first row of its line: the
// gutter shows the line number only there.
row_first_of_line :: proc "contextless" (layout: ^Layout, row: int) -> bool {
	return row == 0 || layout.rows[row - 1].line != layout.rows[row].line
}

// row_end gives the last place that the caret can take on a row: the line
// end of the last row of a line, the end of the text, or, for a row that
// continues on the next row, the start of its last character (the place
// after it is the first place of the next row).
row_end :: proc "contextless" (layout: ^Layout, text: ^Text, row: int) -> int {
	if row + 1 >= layout.row_count {
		return text_length(text)
	}
	next := layout.rows[row + 1]
	if next.line != layout.rows[row].line {
		return int(next.start) - 1 // The line end.
	}
	return previous_character_start(text, int(next.start))
}

// row_bytes_end gives the place after the last byte that a row shows: its
// line end and the next row are not shown on it.
row_bytes_end :: proc "contextless" (layout: ^Layout, text: ^Text, row: int) -> int {
	if row + 1 >= layout.row_count {
		return text_length(text)
	}
	next := layout.rows[row + 1]
	if next.line != layout.rows[row].line {
		return int(next.start) - 1
	}
	return int(next.start)
}

// column_of gives the cell column of a place on its row.
column_of :: proc "contextless" (layout: ^Layout, text: ^Text, row: int, place: int) -> int {
	column := 0
	for at in int(layout.rows[row].start) ..< place {
		column += cell_width(byte_at(text, at), column)
	}
	return column
}

// place_at_column gives the place of a row nearest to a cell column: the
// start of the first character whose middle is past the column. A column
// before the row gives its start; past it, row_end.
place_at_column :: proc "contextless" (layout: ^Layout, text: ^Text, row: int, column: int) -> int {
	end := row_end(layout, text, row)
	place := int(layout.rows[row].start)
	at_column := 0
	for place < end {
		width := cell_width(byte_at(text, place), at_column)
		if 2 * column < 2 * at_column + width {
			return place
		}
		at_column += width
		place += character_length(text, place)
	}
	return end
}

// place_of_line gives the start of a line, from 0, by a binary search
// over the rows: the rows are in the order of their lines. found false: the
// text has no such line, and the place is 0.
place_of_line :: proc "contextless" (layout: ^Layout, line: int) -> (place: int, found: bool) {
	if line < 0 || line >= layout.line_count || layout.row_count <= 0 {
		return 0, false
	}
	low, high := 0, layout.row_count - 1
	for low < high {
		middle := (low + high) / 2
		if int(layout.rows[middle].line) < line {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if int(layout.rows[low].line) != line {
		return 0, false
	}
	return int(layout.rows[low].start), true
}

// line_first_row gives the first display row of the line of a row, by a
// binary search: a reader never walks the rows of a long line.
line_first_row :: proc "contextless" (layout: ^Layout, row: int) -> int {
	line := layout.rows[row].line
	low, high := 0, row
	for low < high {
		middle := (low + high) / 2
		if layout.rows[middle].line < line {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low
}

// column_in_line gives the cell column of a place from the start of its
// line, over each row of the line before the row of the place. Its cost
// follows the line: a caller computes it when the caret moves, not in a
// frame.
column_in_line :: proc "contextless" (layout: ^Layout, text: ^Text, place: int) -> int {
	row := row_of(layout, place)
	column := 0
	for earlier in line_first_row(layout, row) ..< row {
		column += column_of(layout, text, earlier, row_bytes_end(layout, text, earlier))
	}
	return column + column_of(layout, text, row, place)
}

// The moves of the caret.
Motion :: enum u8 {
	Left       = 0, // The character before.
	Right      = 1, // The character after.
	Up         = 2, // The row before, at the goal column.
	Down       = 3, // The row after, at the goal column.
	Line_Start = 4, // The start of the line (Home).
	Line_End   = 5, // The end of the line (End).
	Page_Up    = 6, // The rows of one page before.
	Page_Down  = 7, // The rows of one page after.
	Text_Start = 8, // Control with Home.
	Text_End   = 9, // Control with End.
	Word_Left  = 10, // Control with Left: the start of the word before.
	Word_Right = 11, // Control with Right: the end of the word after.
}

// caret_move moves the caret. With extend (Shift), the anchor stays and
// the selection grows or shrinks; with no extend, nothing is selected
// after it, and Left or Right with a selection goes to its first or its
// last place. page_rows is the rows of one page. The layout is the layout
// of the text now.
caret_move :: proc "contextless" (text: ^Text, layout: ^Layout, motion: Motion, extend: bool, page_rows: int) {
	length := text_length(text)
	keeps_goal := false
	switch motion {
	case .Left:
		if !extend && selection_count(text) > 0 {
			text.caret, _ = selection(text)
		} else if text.caret > 0 {
			text.caret = previous_character_start(text, text.caret)
		}
	case .Right:
		if !extend && selection_count(text) > 0 {
			_, text.caret = selection(text)
		} else if text.caret < length {
			text.caret += character_length(text, text.caret)
		}
	case .Up, .Down, .Page_Up, .Page_Down:
		row := row_of(layout, text.caret)
		if !text.has_goal {
			text.goal_column = column_of(layout, text, row, text.caret)
			text.has_goal = true
		}
		step := 1
		if motion == .Page_Up || motion == .Page_Down {
			step = max(page_rows, 1)
		}
		target := motion == .Up || motion == .Page_Up ? row - step : row + step
		switch {
		case target < 0:
			text.caret = 0
		case target >= layout.row_count:
			text.caret = length
		case:
			text.caret = place_at_column(layout, text, target, text.goal_column)
		}
		keeps_goal = true
	case .Line_Start:
		row := row_of(layout, text.caret)
		for row > 0 && !row_first_of_line(layout, row) {
			row -= 1
		}
		text.caret = int(layout.rows[row].start)
	case .Line_End:
		row := row_of(layout, text.caret)
		for row + 1 < layout.row_count && layout.rows[row + 1].line == layout.rows[row].line {
			row += 1
		}
		text.caret = row_end(layout, text, row)
	case .Text_Start:
		text.caret = 0
	case .Text_End:
		text.caret = length
	case .Word_Left:
		text.caret = word_start_before(text, text.caret)
	case .Word_Right:
		text.caret = word_end_after(text, text.caret)
	}
	if !keeps_goal {
		text.has_goal = false
	}
	if !extend {
		text.anchor = text.caret
	}
}

package text_model

// The edits that a developer makes each day on whole words and whole
// lines: the moves by word, the word and the line of a double and a triple
// press, the indentation, the line end that keeps the indentation, the line
// comments, the move and the copy of lines (src/md/features/editor.md, "The
// editing commands").
//
// Each command reads and writes only the lines that the selection touches,
// so its cost follows those lines, never the whole text. Each command
// checks its room before the first byte changes: a refused command changes
// nothing, the selection too.

// The classes of the bytes that a move by word and a double press read.
// Each byte of a character past ASCII is of the class Word, so a run of
// one class always ends at the start of a character.
Character_Class :: enum u8 {
	Space       = 0, // A space or a tab.
	Line_End    = 1,
	Word        = 2, // A letter, a digit, the underscore, or a character past ASCII.
	Punctuation = 3, // Each other character of ASCII.
}

// The unit that a press of Tab adds and Shift+Tab removes.
Indent_Unit :: enum u8 {
	Tab         = 0,
	Two_Spaces  = 1, // The canonical form of Lex (src/md/features/lex_tools.md).
	Four_Spaces = 2,
}

// The rule of the indentation of a document: its unit, and whether a line
// end after an open bracket adds one unit.
Indentation :: struct {
	unit:               Indent_Unit,
	after_open_bracket: bool,
}

// The direction of a move of lines.
Line_Direction :: enum u8 {
	Up   = 0,
	Down = 1,
}

@(rodata)
indent_unit_bytes := [Indent_Unit]string {
	.Tab         = "\t",
	.Two_Spaces  = "  ",
	.Four_Spaces = "    ",
}

// The cells that Shift+Tab removes from a line that starts with spaces.
@(rodata)
indent_unit_cells := [Indent_Unit]int {
	.Tab         = TAB_WIDTH,
	.Two_Spaces  = 2,
	.Four_Spaces = 4,
}

character_class_of_byte :: proc "contextless" (value: u8) -> Character_Class {
	switch {
	case value == ' ' || value == TAB:
		return .Space
	case value == LINE_END:
		return .Line_End
	case value >= 0x80:
		return .Word
	case value >= 'a' && value <= 'z' || value >= 'A' && value <= 'Z' || value >= '0' && value <= '9' || value == '_':
		return .Word
	}
	return .Punctuation
}

// word_end_after gives the place of Ctrl+Right: past the spaces, then past
// one run of a word or of punctuation. From a line end, the start of the
// next line.
word_end_after :: proc "contextless" (text: ^Text, place: int) -> int {
	length := text_length(text)
	at := clamp(place, 0, length)
	if at >= length {
		return length
	}
	if byte_at(text, at) == LINE_END {
		return at + 1
	}
	for at < length && character_class_of_byte(byte_at(text, at)) == .Space {
		at += 1
	}
	if at < length {
		class := character_class_of_byte(byte_at(text, at))
		if class != .Line_End {
			for at < length && character_class_of_byte(byte_at(text, at)) == class {
				at += 1
			}
		}
	}
	return at
}

// word_start_before gives the place of Ctrl+Left: before the spaces, then
// before one run of a word or of punctuation. From the start of a line, the
// end of the line before.
word_start_before :: proc "contextless" (text: ^Text, place: int) -> int {
	at := clamp(place, 0, text_length(text))
	if at == 0 {
		return 0
	}
	if byte_at(text, at - 1) == LINE_END {
		return at - 1
	}
	for at > 0 && character_class_of_byte(byte_at(text, at - 1)) == .Space {
		at -= 1
	}
	if at > 0 {
		class := character_class_of_byte(byte_at(text, at - 1))
		if class != .Line_End {
			for at > 0 && character_class_of_byte(byte_at(text, at - 1)) == class {
				at -= 1
			}
		}
	}
	return at
}

// word_range_at gives the run of one class that a double press selects:
// the run of the character at a place, or of the character before it when
// the place is at the end of a line. An empty line gives an empty range.
word_range_at :: proc "contextless" (text: ^Text, place: int) -> (first, last: int) {
	length := text_length(text)
	at := character_start_at_or_before(text, place)
	if at >= length || byte_at(text, at) == LINE_END {
		if at == 0 || byte_at(text, at - 1) == LINE_END {
			return at, at
		}
		at = previous_character_start(text, at)
	}
	class := character_class_of_byte(byte_at(text, at))
	first, last = at, at
	for first > 0 && character_class_of_byte(byte_at(text, first - 1)) == class {
		first -= 1
	}
	for last < length && character_class_of_byte(byte_at(text, last)) == class {
		last += 1
	}
	return first, last
}

// line_start_of gives the start of the line that holds a place.
line_start_of :: proc "contextless" (text: ^Text, place: int) -> int {
	at := clamp(place, 0, text_length(text))
	for at > 0 && byte_at(text, at - 1) != LINE_END {
		at -= 1
	}
	return at
}

// line_end_of gives the place of the line end of the line that holds a
// place, or the end of the text for the last line.
line_end_of :: proc "contextless" (text: ^Text, place: int) -> int {
	length := text_length(text)
	at := clamp(place, 0, length)
	for at < length && byte_at(text, at) != LINE_END {
		at += 1
	}
	return at
}

// line_range_at gives the line that a triple press selects: the line with
// its line end, so a cut takes the whole line.
line_range_at :: proc "contextless" (text: ^Text, place: int) -> (first, last: int) {
	first = line_start_of(text, place)
	last = line_end_of(text, place)
	if last < text_length(text) {
		last += 1
	}
	return first, last
}

// selected_lines gives the start of the first and of the last line that
// the selection touches. A selection that ends at the start of a line does
// not take that line: Shift+Down over whole lines leaves the caret there.
selected_lines :: proc "contextless" (text: ^Text) -> (first_line_start, last_line_start: int) {
	first, last := selection(text)
	if last > first && byte_at(text, last - 1) == LINE_END {
		last -= 1
	}
	return line_start_of(text, first), line_start_of(text, last)
}

// selection_spans_lines says whether the selection touches more than one
// line: Tab then indents the lines in place of the selection.
selection_spans_lines :: proc "contextless" (text: ^Text) -> bool {
	first_line_start, last_line_start := selected_lines(text)
	return first_line_start != last_line_start
}

// bytes_insert_at puts bytes at a place, with the room already checked.
// The caller places the caret and the anchor.
@(private)
bytes_insert_at :: proc "contextless" (text: ^Text, place: int, bytes: []u8) {
	gap_move(text, place)
	storage := text_storage(text)
	copy(storage[text.before_count:text.before_count + len(bytes)], bytes)
	text.before_count += len(bytes)
}

// bytes_remove_at removes the bytes from first to last. The caller places
// the caret and the anchor.
@(private)
bytes_remove_at :: proc "contextless" (text: ^Text, first, last: int) {
	gap_move(text, last)
	text.before_count -= last - first
}

// room_for checks that the text can grow by added bytes.
@(private)
room_for :: proc "contextless" (text: ^Text, added: int) -> bool {
	length := text_length(text)
	if added < 0 || added > max(int) - length {
		return false
	}
	return text_ensure_capacity(text, length + added)
}

// place_after_insert moves a place past an insert of count bytes at a
// place that is at or before it.
@(private)
place_after_insert :: proc "contextless" (place: ^int, at: int, count: int) {
	if place^ >= at {
		place^ += count
	}
}

// place_after_remove moves a place for a removal of the bytes from first
// to last: a place inside them goes to first.
@(private)
place_after_remove :: proc "contextless" (place: ^int, first, last: int) {
	if place^ >= last {
		place^ -= last - first
	} else if place^ > first {
		place^ = first
	}
}

// text_delete_word_before is Ctrl+Backspace: it removes the selection, or
// the bytes from the place of Ctrl+Left to the caret. false: nothing to
// remove.
text_delete_word_before :: proc "contextless" (text: ^Text) -> bool {
	if selection_count(text) > 0 {
		return selection_delete(text)
	}
	first := word_start_before(text, text.caret)
	if first == text.caret {
		return false
	}
	range_remove(text, first, text.caret)
	return true
}

// text_delete_word_after is Ctrl+Delete: it removes the selection, or the
// bytes from the caret to the place of Ctrl+Right. false: nothing to remove.
text_delete_word_after :: proc "contextless" (text: ^Text) -> bool {
	if selection_count(text) > 0 {
		return selection_delete(text)
	}
	last := word_end_after(text, text.caret)
	if last == text.caret {
		return false
	}
	range_remove(text, text.caret, last)
	return true
}

// leading_space_end gives the place after the spaces and tabs at the start
// of a line, at most limit.
@(private)
leading_space_end :: proc "contextless" (text: ^Text, line_start: int, limit: int) -> int {
	at := line_start
	for at < limit && character_class_of_byte(byte_at(text, at)) == .Space {
		at += 1
	}
	return at
}

// unit_known says whether a unit names a member of Indent_Unit: a value
// from a record of the caller is checked before it indexes a table.
@(private)
unit_known :: proc "contextless" (unit: Indent_Unit) -> bool {
	return unit >= min(Indent_Unit) && unit <= max(Indent_Unit)
}

// text_insert_line_end_with_indent is Enter: a line end in place of the
// selection, then the spaces and tabs that start the line of the caret, and
// one unit more after an open bracket when the rule asks for it.
text_insert_line_end_with_indent :: proc "contextless" (text: ^Text, rule: Indentation) -> Edit_Problem {
	if !unit_known(rule.unit) {
		return .Not_Text
	}
	first, last := selection(text)
	line_start := line_start_of(text, first)
	indent_end := leading_space_end(text, line_start, first)
	extra := ""
	if rule.after_open_bracket {
		before := first
		for before > line_start && character_class_of_byte(byte_at(text, before - 1)) == .Space {
			before -= 1
		}
		if before > line_start {
			switch byte_at(text, before - 1) {
			case '{', '(', '[':
				extra = indent_unit_bytes[rule.unit]
			}
		}
	}
	indent_count := indent_end - line_start
	added := 1 + indent_count + len(extra) - (last - first)
	if !room_for(text, max(added, 0)) {
		return .Too_Long
	}
	if last > first {
		bytes_remove_at(text, first, last)
	}
	line_end := [1]u8{LINE_END}
	bytes_insert_at(text, first, line_end[:])
	// The indentation is before the gap, at the start of the line: the
	// copy reads it there.
	storage := text_storage(text)
	for offset in 0 ..< indent_count {
		storage[text.before_count + offset] = storage[line_start + offset]
	}
	text.before_count += indent_count
	if len(extra) > 0 {
		bytes_insert_at(text, text.before_count, transmute([]u8)extra)
	}
	text.caret, text.anchor, text.has_goal = text.before_count, text.before_count, false
	return .None
}

// text_insert_character_with_indent puts a typed character at the caret.
// When the rule adds a unit after an open bracket, a closing bracket typed
// after only spaces and tabs on its line first removes one unit, so it
// lines up with the line that opened the block. The removal frees at least
// the byte that the bracket takes: the insert after it always fits.
text_insert_character_with_indent :: proc "contextless" (text: ^Text, character: rune, rule: Indentation) -> Edit_Problem {
	closing := character == '}' || character == ')' || character == ']'
	if closing && rule.after_open_bracket && unit_known(rule.unit) && selection_count(text) == 0 {
		line_start := line_start_of(text, text.caret)
		if text.caret > line_start && leading_space_end(text, line_start, text.caret) == text.caret {
			width := outdent_width(text, line_start, rule.unit)
			if width > 0 {
				bytes_remove_at(text, line_start, line_start + width)
				text.caret -= width
				text.anchor = text.caret
			}
		}
	}
	return text_insert_character(text, character)
}

// text_insert_indent is Tab with no selection over lines: one unit in place
// of the selection.
text_insert_indent :: proc "contextless" (text: ^Text, unit: Indent_Unit) -> Edit_Problem {
	if !unit_known(unit) {
		return .Not_Text
	}
	return text_insert(text, transmute([]u8)indent_unit_bytes[unit])
}

// lines_indent is Tab over a selection of lines: one unit at the start of
// each line that the selection touches. The selection keeps its bytes.
lines_indent :: proc "contextless" (text: ^Text, unit: Indent_Unit) -> Edit_Problem {
	if !unit_known(unit) {
		return .Not_Text
	}
	bytes := transmute([]u8)indent_unit_bytes[unit]
	first_line_start, last_line_start := selected_lines(text)
	lines := 1
	for start := last_line_start; start > first_line_start; start = line_start_of(text, start - 1) {
		lines += 1
	}
	if lines > max(int) / len(bytes) || !room_for(text, lines * len(bytes)) {
		return .Too_Long
	}
	anchor, caret := text.anchor, text.caret
	// From the last line to the first: an insert moves only the bytes
	// after it, so the starts of the lines before it stay true.
	start := last_line_start
	for {
		bytes_insert_at(text, start, bytes)
		place_after_insert(&anchor, start, len(bytes))
		place_after_insert(&caret, start, len(bytes))
		if start == first_line_start {
			break
		}
		start = line_start_of(text, start - 1)
	}
	text.anchor, text.caret, text.has_goal = anchor, caret, false
	return .None
}

// outdent_width gives the bytes that Shift+Tab removes at the start of a
// line: one tab, or the spaces of one unit, or fewer spaces when the line
// has fewer.
@(private)
outdent_width :: proc "contextless" (text: ^Text, line_start: int, unit: Indent_Unit) -> int {
	length := text_length(text)
	if line_start < length && byte_at(text, line_start) == TAB {
		return 1
	}
	at := line_start
	for at < length && at - line_start < indent_unit_cells[unit] && byte_at(text, at) == ' ' {
		at += 1
	}
	return at - line_start
}

// lines_outdent is Shift+Tab: it removes one unit from the start of each
// line that the selection touches, or of the line of the caret. false: no
// line starts with a space or a tab.
lines_outdent :: proc "contextless" (text: ^Text, unit: Indent_Unit) -> bool {
	if !unit_known(unit) {
		return false
	}
	first_line_start, last_line_start := selected_lines(text)
	anchor, caret := text.anchor, text.caret
	removed := false
	start := last_line_start
	for {
		width := outdent_width(text, start, unit)
		if width > 0 {
			bytes_remove_at(text, start, start + width)
			place_after_remove(&anchor, start, start + width)
			place_after_remove(&caret, start, start + width)
			removed = true
		}
		if start == first_line_start {
			break
		}
		start = line_start_of(text, start - 1)
	}
	if removed {
		text.anchor, text.caret, text.has_goal = anchor, caret, false
	}
	return removed
}

// line_is_blank says whether a line holds only spaces and tabs.
@(private)
line_is_blank :: proc "contextless" (text: ^Text, line_start: int) -> bool {
	end := line_end_of(text, line_start)
	return leading_space_end(text, line_start, end) == end
}

// line_has_prefix says whether the bytes at a place are the prefix.
@(private)
line_has_prefix :: proc "contextless" (text: ^Text, place: int, prefix: string) -> bool {
	if place + len(prefix) > text_length(text) {
		return false
	}
	for offset in 0 ..< len(prefix) {
		if byte_at(text, place + offset) != prefix[offset] {
			return false
		}
	}
	return true
}

// lines_toggle_comment is Ctrl+/: when each line of the selection that is
// not blank starts with the prefix of a line comment after its
// indentation, it removes the prefix and one space after it; otherwise it
// adds the prefix and a space after the indentation of each such line.
// Blank lines do not change. Empty: the prefix is empty, or each line is
// blank. Not_Text: the prefix is not text, or holds a space, a tab or a
// line end.
lines_toggle_comment :: proc "contextless" (text: ^Text, prefix: string) -> Edit_Problem {
	if len(prefix) == 0 {
		return .Empty
	}
	if !text_valid(transmute([]u8)prefix) {
		return .Not_Text
	}
	for index in 0 ..< len(prefix) {
		if character_class_of_byte(prefix[index]) == .Space || prefix[index] == LINE_END {
			return .Not_Text
		}
	}
	first_line_start, last_line_start := selected_lines(text)
	commented, written := 0, 0
	start := last_line_start
	for {
		if !line_is_blank(text, start) {
			written += 1
			if line_has_prefix(text, leading_space_end(text, start, text_length(text)), prefix) {
				commented += 1
			}
		}
		if start == first_line_start {
			break
		}
		start = line_start_of(text, start - 1)
	}
	if written == 0 {
		return .Empty
	}
	adding := commented < written
	added_bytes := len(prefix) + 1
	if adding && (written > max(int) / added_bytes || !room_for(text, written * added_bytes)) {
		return .Too_Long
	}
	anchor, caret := text.anchor, text.caret
	start = last_line_start
	for {
		if !line_is_blank(text, start) {
			at := leading_space_end(text, start, text_length(text))
			if adding {
				bytes_insert_at(text, at, transmute([]u8)prefix)
				space := [1]u8{' '}
				bytes_insert_at(text, at + len(prefix), space[:])
				place_after_insert(&anchor, at, added_bytes)
				place_after_insert(&caret, at, added_bytes)
			} else {
				end := at + len(prefix)
				if end < text_length(text) && byte_at(text, end) == ' ' {
					end += 1
				}
				bytes_remove_at(text, at, end)
				place_after_remove(&anchor, at, end)
				place_after_remove(&caret, at, end)
			}
		}
		if start == first_line_start {
			break
		}
		start = line_start_of(text, start - 1)
	}
	text.anchor, text.caret, text.has_goal = anchor, caret, false
	return .None
}

// bytes_reverse reverses the bytes of a part of the text that the gap does
// not cut.
@(private)
bytes_reverse :: proc "contextless" (storage: []u8, first, last: int) {
	low, high := first, last - 1
	for low < high {
		storage[low], storage[high] = storage[high], storage[low]
		low += 1
		high -= 1
	}
}

// swap_around_line_end makes "X\nY" from first to last, with its line end
// at middle, into "Y\nX", in place: three reversals, so the swap needs no
// copy of either part.
@(private)
swap_around_line_end :: proc "contextless" (text: ^Text, first, middle, last: int) {
	gap_move(text, last)
	storage := text_storage(text)
	second_length := last - middle - 1
	bytes_reverse(storage, first, last)
	bytes_reverse(storage, first, first + second_length)
	bytes_reverse(storage, first + second_length + 1, last)
}

// lines_move is Alt+Up and Alt+Down: the lines that the selection touches
// change places with the line before or after them, and the selection moves
// with its bytes. false: no line is there, or the direction names no member.
lines_move :: proc "contextless" (text: ^Text, direction: Line_Direction) -> bool {
	first_line_start, last_line_start := selected_lines(text)
	block_end := line_end_of(text, last_line_start)
	shift: int
	switch direction {
	case .Up:
		if first_line_start == 0 {
			return false
		}
		neighbor_start := line_start_of(text, first_line_start - 1)
		swap_around_line_end(text, neighbor_start, first_line_start - 1, block_end)
		shift = neighbor_start - first_line_start
	case .Down:
		if block_end >= text_length(text) {
			return false
		}
		neighbor_end := line_end_of(text, block_end + 1)
		swap_around_line_end(text, first_line_start, block_end, neighbor_end)
		shift = neighbor_end - block_end
	case:
		return false
	}
	text.anchor += shift
	text.caret += shift
	text.has_goal = false
	return true
}

// lines_duplicate is Ctrl+D: a copy of the lines that the selection
// touches goes after them, and the selection moves to the copy.
lines_duplicate :: proc "contextless" (text: ^Text) -> Edit_Problem {
	first_line_start, last_line_start := selected_lines(text)
	block_end := line_end_of(text, last_line_start)
	block_length := block_end - first_line_start
	if !room_for(text, block_length + 1) {
		return .Too_Long
	}
	gap_move(text, block_end)
	storage := text_storage(text)
	storage[text.before_count] = LINE_END
	// The lines are before the gap and the copy goes into the gap: the
	// two parts do not overlap.
	copy(storage[text.before_count + 1:text.before_count + 1 + block_length], storage[first_line_start:block_end])
	text.before_count += block_length + 1
	text.anchor += block_length + 1
	text.caret += block_length + 1
	text.has_goal = false
	return .None
}

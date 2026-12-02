#+build !freestanding
#+build !modus
package terminal_records

import "core:math"
import "core:testing"
import "modus:contract/code_runs"
import "modus:graphics"

// The least contrast of a color of code on the surfaces where the terminal
// draws code: the text and the edit line on the background, a row of the
// completion list on the card.
CODE_CONTRAST_LEAST :: 4.5

// contrast_ratio gives the contrast ratio of two colors (WCAG 2), as the
// tests of the site compute it.
contrast_ratio :: proc(first, second: graphics.Color) -> f64 {
	luminance :: proc(color: graphics.Color) -> f64 {
		channel :: proc(value: u32) -> f64 {
			part := f64(value) / 255
			return part <= 0.03928 ? part / 12.92 : math.pow((part + 0.055) / 1.055, 2.4)
		}
		value := u32(color)
		return 0.2126 * channel((value >> 16) & 0xFF) + 0.7152 * channel((value >> 8) & 0xFF) + 0.0722 * channel(value & 0xFF)
	}
	lighter, darker := luminance(first), luminance(second)
	if lighter < darker {
		lighter, darker = darker, lighter
	}
	return (lighter + 0.05) / (darker + 0.05)
}

// Each kind with a color keeps its contrast on the background and on the
// card; the plain parts have the text color; the chosen row keeps its
// contrast too.
@(test)
code_colors_keep_their_contrast :: proc(t: ^testing.T) {
	surfaces := [?]graphics.Color{graphics.colors.background, graphics.colors.card_top, graphics.colors.card_bottom}
	for kind in code_runs.Code_Kind {
		color := code_kind_color(kind, graphics.colors.text)
		for surface in surfaces {
			ratio := contrast_ratio(color, surface)
			testing.expectf(t, ratio >= CODE_CONTRAST_LEAST, "the kind %v (%06x) on %06x: a contrast of %.2f; at least %.1f", kind, u32(color), u32(surface), ratio, CODE_CONTRAST_LEAST)
		}
	}
	// The chosen row: its text is white on the chosen blue, and a matched
	// character is the reverse, the chosen blue on a white cell. Both keep
	// the same bound as the colors of code.
	white := contrast_ratio(graphics.COLOR_WHITE, graphics.colors.chosen)
	testing.expectf(t, white >= CODE_CONTRAST_LEAST, "white on the chosen row: %.2f; at least %.1f", white, CODE_CONTRAST_LEAST)
	matched := contrast_ratio(graphics.colors.chosen, graphics.COLOR_WHITE)
	testing.expectf(t, matched >= CODE_CONTRAST_LEAST, "a matched character of the chosen row: %.2f; at least %.1f", matched, CODE_CONTRAST_LEAST)
	// The chosen color is the title blue at 96 percent: a chosen row is
	// still read as the blue of the desktop.
	testing.expect_value(t, graphics.Color(graphics.colors.chosen), graphics.shade(graphics.colors.title, 96))
	// The site and the terminal read one table: the colors of a type and
	// of a literal on a dark surface.
	testing.expect_value(t, code_kind_color(.Type, 0), graphics.code_class_color(.Type, graphics.appearance))
	testing.expect_value(t, code_kind_color(.Number, 0), graphics.code_class_color(.Literal, graphics.appearance))
	// A text still typed has the color of a text: no change at each key.
	testing.expect_value(t, code_kind_classes[.Text_Unfinished], code_kind_classes[.Text])
	testing.expect_value(t, code_kind_color(.Text_Unfinished, 0), code_kind_color(.Text, 0))
}

// A tone byte of a Style that names no tone is refused: one past the last
// tone, and the largest byte. Each tone comes back from its own byte.
@(test)
tone_of_byte_refuses_a_byte_that_names_no_tone :: proc(t: ^testing.T) {
	refused_bytes := [?]u8{u8(max(Tone)) + 1, 200, max(u8)}
	for value in refused_bytes {
		_, ok := tone_of_byte(value)
		testing.expectf(t, !ok, "the byte %d names no tone, and it is taken", value)
	}
	for member in Tone {
		tone, ok := tone_of_byte(u8(member))
		testing.expect(t, ok)
		testing.expect_value(t, tone, member)
	}
}

// test_run writes one run with the byte of its kind, as a process does.
test_run :: proc(start: u16, length: u8, kind: code_runs.Code_Kind) -> code_runs.Code_Run {
	return {start = start, length = length, kind = u8(kind)}
}

// The runs of a row whose icon names no icon go with the refused row: the
// next row of that number, in this list or in a later one, is plain.
@(test)
the_runs_of_a_refused_row_do_not_wait :: proc(t: ^testing.T) {
	keeping: List_Keeping
	name := "monitor.count"
	runs := [3]code_runs.Code_Run{test_run(0, 7, .Module), test_run(7, 1, .Operator), test_run(8, 5, .Function)}
	bytes := transmute([12]u8)runs
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = 1}, bytes[:], nil)
	list_keep_row(&keeping, {0 = 1, 1 = 13, 4 = u64(max(List_Icon)) + 1}, transmute([]u8)name, nil)
	testing.expect_value(t, keeping.rows_refused, 1)
	testing.expect_value(t, keeping.pending[1].count, 0)
	list_keep_row(&keeping, {0 = 1, 1 = 13}, transmute([]u8)name, nil)
	list_keep_show(&keeping, {0 = 2, 1 = NO_CHOICE})
	testing.expect_value(t, keeping.shown.rows[1].code.count, 0)
	testing.expect_value(t, keeping.shown.rows[1].length, len(name))
	testing.expect_value(t, keeping.runs_refused, 0)
}

// A list row takes the runs that came for its number before it; a row with
// no runs before it is plain; runs that do not fit leave the row plain and
// whole, and are counted.
@(test)
list_rows_take_their_runs :: proc(t: ^testing.T) {
	keeping: List_Keeping
	name := "monitor.count"
	runs := [3]code_runs.Code_Run{test_run(0, 7, .Module), test_run(7, 1, .Operator), test_run(8, 5, .Function)}
	bytes := transmute([12]u8)runs
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = 0}, bytes[:], nil)
	list_keep_row(&keeping, {0 = 0, 1 = 13}, transmute([]u8)name, nil)
	list_keep_row(&keeping, {0 = 1, 1 = 13}, transmute([]u8)name, nil) // No runs: plain.
	// Runs for the row 2 that pass its text of 5 bytes.
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = 2}, bytes[:], nil)
	list_keep_row(&keeping, {0 = 2, 1 = 5}, transmute([]u8)name[:5], nil)
	list_keep_show(&keeping, {0 = 3, 1 = 0, 3 = 3})
	testing.expect_value(t, keeping.shown.rows[0].code.count, 3)
	testing.expect_value(t, keeping.shown.rows[1].code.count, 0)
	testing.expect_value(t, keeping.shown.rows[2].code.count, 0)
	testing.expect_value(t, keeping.shown.rows[2].length, 5) // The text is whole.
	testing.expect_value(t, keeping.runs_refused, 1)
	// The runs went to one row: the next row 0 is plain.
	list_keep_row(&keeping, {0 = 0, 1 = 13}, transmute([]u8)name, nil)
	testing.expect_value(t, keeping.next[0].code.count, 0)
	// A row past the rows, and bytes that are no runs: counted, not kept.
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = LIST_ROWS}, bytes[:], nil)
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = 3}, bytes[:5], nil)
	testing.expect_value(t, keeping.runs_refused, 3)
	testing.expect_value(t, keeping.pending[3].count, 0)
	// The count stays when the process stops; the runs go.
	list_keep_code_runs(&keeping, {0 = u64(Kind.List_Row), 1 = 4}, bytes[:], nil)
	list_keep_forget(&keeping)
	testing.expect_value(t, keeping.runs_refused, 3)
	testing.expect_value(t, keeping.pending[4].count, 0)
}

// The kind of a Text run lives in a byte that was reserved: the style keeps
// its size, and the zero style has no kind.
@(test)
style_holds_a_code_kind :: proc(t: ^testing.T) {
	testing.expect_value(t, size_of(Style), 8)
	style: Style
	testing.expect_value(t, style.code, u8(code_runs.Code_Kind.None))
	style = {tone = u8(Tone.Strong), code = u8(code_runs.Code_Kind.Type)}
	testing.expect_value(t, (transmute([8]u8)style)[2], u8(code_runs.Code_Kind.Type))
}

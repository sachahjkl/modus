// The marks of lexpkgs, the catalog of libraries of modus
// (src/md/features/lexpkgs_mark.md). Each is a
// member of Mark, drawn by the procedures of mark.odin on the grid of the
// heron, in the colors of the parts of the heron. The crates are the main
// mark; the heron with a crate is a secondary mark, for a place that wants
// to say that lexpkgs comes from modus.
package mark

import "modus:graphics"

// Three crates stacked on the water: two at the bottom, one on top. Each
// crate is one part in a color of the heron, with a pale lid one cell wider
// than its body on each side and a handle in the flat color of the eye.
@(rodata)
lexpkgs_crates_rows := [MARK_GRID_SIZE]string {
	"........................",
	"........................",
	"........................",
	"......hhhhhhhhhhh.......",
	"......hhhhhhhhhhh.......",
	".......yyyyyyyyy........",
	".......yyyyyyyyy........",
	".......yyykkkyyy........",
	".......yyyyyyyyy........",
	".......yyyyyyyyy........",
	".......yyyyyyyyy........",
	".......yyyyyyyyy........",
	"hhhhhhhhhhh.hhhhhhhhhhh.",
	"hhhhhhhhhhh.hhhhhhhhhhh.",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbkkkbbb...vvvkkkvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	".bbbbbbbbb...vvvvvvvvv..",
	"tttttttttttttttttttttt..",
	"...ttttttttttttttttttttt",
}

@(rodata)
lexpkgs_crates_parts := [?]Part {
	{letter = 'y', color_on_dark = graphics.DARK_BOOT_PROGRAM, color_on_light = graphics.DARK_BOOT_PROGRAM, box = {7, 5, 15, 11}}, // The top crate.
	{letter = 'b', color_on_dark = graphics.DARK_KERNEL, color_on_light = graphics.DARK_KERNEL, box = {1, 14, 9, 21}}, // The crate at the bottom left.
	{letter = 'v', color_on_dark = graphics.DARK_FIRMWARE, color_on_light = graphics.DARK_FIRMWARE, box = {13, 14, 21, 21}}, // The crate at the bottom right.
	{letter = 'h', color_on_dark = graphics.DARK_TEXT, color_on_light = 0x9FB2C8, box = {0, 3, 22, 13}}, // The lids of the three crates: pale, darker on a light background, as the neck of the heron.
	{letter = 'k', color_on_dark = BACKGROUND_DARK, color_on_light = BACKGROUND_DARK, flat = true, box = {4, 7, 18, 16}}, // The handles: one flat color, as the eye of the heron.
	{letter = 't', color_on_dark = graphics.DARK_MEMORY, color_on_light = graphics.DARK_MEMORY, box = {0, 22, 23, 23}}, // The water.
}

// The heron of modus, its cells unchanged, with a crate that hangs from its
// beak by a cord.
@(rodata)
lexpkgs_heron_with_crate_rows := [MARK_GRID_SIZE]string {
	"..............vv........",
	"...............hhhh.....",
	"..............hhhkhyyyyy",
	"...............hhhhyyy..",
	"...............hh....r..",
	"...............hh....r..",
	"..............hh.....r..",
	".............hh....lllll",
	".............hh....ccccc",
	"..............hh...cnnnc",
	"..............hhh..ccccc",
	"......bbbbbbbbbhh..ccccc",
	"....bbbbbbbbbbbbh..ccccc",
	"..vvbbbddddddbbbb.......",
	".vvvbbbbddddbbbb........",
	"vvv..bbbbbbbbbb.........",
	".........o..o...........",
	".........o..o...........",
	".........o...o..........",
	".........o....o.........",
	".........o...o..........",
	".........o..o...........",
	"..tttttttooottttttt.....",
	".....ttttttttttttttt....",
}

@(rodata)
lexpkgs_heron_with_crate_parts := [?]Part {
	{letter = 'v', color_on_dark = graphics.DARK_FIRMWARE, color_on_light = graphics.DARK_FIRMWARE, box = {0, 0, 15, 15}}, // The crest and the tail: one part.
	{letter = 'h', color_on_dark = graphics.DARK_TEXT, color_on_light = 0x9FB2C8, box = {13, 1, 18, 12}}, // The head and the neck.
	{letter = 'k', color_on_dark = BACKGROUND_DARK, color_on_light = BACKGROUND_DARK, flat = true, box = {17, 2, 17, 2}}, // The eye.
	{letter = 'y', color_on_dark = graphics.DARK_BOOT_PROGRAM, color_on_light = graphics.DARK_BOOT_PROGRAM, box = {19, 2, 23, 3}}, // The beak.
	{letter = 'b', color_on_dark = graphics.DARK_KERNEL, color_on_light = graphics.DARK_KERNEL, box = {4, 11, 16, 15}}, // The body.
	{letter = 'd', color_on_dark = 0x2F6FC0, color_on_light = 0x2F6FC0, box = {7, 13, 12, 14}}, // The wing.
	{letter = 'o', color_on_dark = graphics.DARK_BOOT_PROGRAM, color_on_light = graphics.DARK_BOOT_PROGRAM, box = {9, 16, 14, 22}}, // The legs.
	{letter = 't', color_on_dark = graphics.DARK_MEMORY, color_on_light = graphics.DARK_MEMORY, box = {2, 22, 19, 23}}, // The water.
	{letter = 'r', color_on_dark = graphics.DARK_TEXT, color_on_light = 0x9FB2C8, box = {21, 4, 21, 6}}, // The cord from the beak to the crate: pale, as the lid.
	{letter = 'l', color_on_dark = graphics.DARK_TEXT, color_on_light = 0x9FB2C8, box = {19, 7, 23, 7}}, // The lid of the crate.
	{letter = 'c', color_on_dark = graphics.DARK_FIRMWARE, color_on_light = graphics.DARK_FIRMWARE, box = {19, 8, 23, 12}}, // The crate: the color of the crest and the tail.
	{letter = 'n', color_on_dark = BACKGROUND_DARK, color_on_light = BACKGROUND_DARK, flat = true, box = {20, 9, 22, 9}}, // The handle of the crate: one flat color, as the eye.
}

// The name "lexpkgs" has 9 rows: two at the top for the stems of the l and
// the k, five for the body of each letter, and two at the bottom for the
// tails of the p and the g.
LEXPKGS_NAME_ROWS :: 9
LEXPKGS_NAME_LETTER_COUNT :: 7 // The letters of "lexpkgs".
// The columns of the whole name: the l is 1 column wide, the six other
// letters 5, and the 6 gaps 2 each. A host test sums the rows to check it.
LEXPKGS_NAME_COLUMNS :: 1 + 6 * NAME_LETTER_COLUMNS + (LEXPKGS_NAME_LETTER_COUNT - 1) * NAME_GAP_COLUMNS

// The cells of each letter of the name "lexpkgs", by row: '1' is a filled
// cell.
@(rodata)
lexpkgs_name_letters := [LEXPKGS_NAME_LETTER_COUNT][LEXPKGS_NAME_ROWS]string {
	{"1", "1", "1", "1", "1", "1", "1", ".", "."}, // l: one column, so that the gap to the e is the gap of every other pair of letters.
	{".....", ".....", "11111", "1...1", "11111", "1....", "11111", ".....", "....."}, // e
	{".....", ".....", "1...1", ".1.1.", "..1..", ".1.1.", "1...1", ".....", "....."}, // x
	{".....", ".....", "11111", "1...1", "1...1", "1...1", "11111", "1....", "1...."}, // p
	{"1....", "1....", "1...1", "1..1.", "111..", "1..1.", "1...1", ".....", "....."}, // k
	{".....", ".....", "11111", "1...1", "1...1", "1...1", "11111", "....1", "11111"}, // g
	{".....", ".....", "11111", "1....", "11111", "....1", "11111", ".....", "....."}, // s
}

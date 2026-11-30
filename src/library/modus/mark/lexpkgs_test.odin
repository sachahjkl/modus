#+build !freestanding
#+build !modus
package mark

import "core:testing"

// A word becomes a mark only through the table of the names: each name
// gives its member, and a word that names no mark is refused, also a name
// with another case, a space, a character after it, or a part of a name.
@(test)
a_word_that_names_no_mark_is_refused :: proc(t: ^testing.T) {
	for name, which in mark_names {
		found_mark, found := mark_of_name(name)
		testing.expectf(t, found && found_mark == which, "the name %s gives %v, found %v", name, found_mark, found)
	}
	refused := [?]string{"", "heron", "lexpkgs", "Modus_Heron", "MODUS_HERON", "modus_heron ", " lexpkgs_crates", "lexpkgs_crate", "lexpkgs_crates\x00", "lexpkgs_heron_with_crates"}
	for word in refused {
		_, found := mark_of_name(word)
		testing.expectf(t, !found, "the word %q names a mark", word)
	}
}

// Every mark draws in both variants at the edges of the cell size: a pixel
// is covered exactly where a cell of its rows is filled, at 1, 2 and 7
// pixels for a cell, on both backgrounds; the smooth variant draws nothing
// at 1; a cell size of 0 or past the limit draws nothing.
@(test)
every_mark_draws_in_every_variant :: proc(t: ^testing.T) {
	for which in Mark {
		rows := mark_rows(which)
		filled := 0
		for row in rows {
			for index in 0 ..< len(row) {
				if row[index] != '.' {
					filled += 1
				}
			}
		}
		testing.expectf(t, filled > 0, "the mark %s has no cell", mark_names[which])
		for variant in Variant {
			cell_sizes := [?]int{1, 2, 7}
			for cell_size in cell_sizes {
				covered_count := 0
				for y in 0 ..< mark_size(cell_size) {
					for x in 0 ..< mark_size(cell_size) {
						_, covered := mark_pixel(which, cell_size, x, y, variant, false)
						_, covered_on_light := mark_pixel(which, cell_size, x, y, variant, true)
						if covered != covered_on_light {
							testing.expectf(t, false, "%s: the pixel %d, %d is covered on one background only", mark_names[which], x, y)
							return
						}
						if covered {
							covered_count += 1
						}
					}
				}
				expected := filled * cell_size * cell_size if variant_is_drawn(variant, cell_size) else 0
				testing.expectf(t, covered_count == expected, "%s, %v at %d: %d pixels covered, not %d", mark_names[which], variant, cell_size, covered_count, expected)
			}
			_, covered := mark_pixel(which, 0, 0, 0, variant, false)
			testing.expect(t, !covered)
			_, covered = mark_pixel(which, CELL_SIZE_LIMIT + 1, 0, 0, variant, false)
			testing.expect(t, !covered)
			_, covered = mark_pixel(which, 1, MARK_GRID_SIZE, 0, variant, false)
			testing.expect(t, !covered)
			_, covered = mark_pixel(which, 1, -1, 0, variant, false)
			testing.expect(t, !covered)
		}
		_, found := mark_cell_part(which, MARK_GRID_SIZE, 0)
		testing.expect(t, !found)
		_, found = mark_cell_part(which, 0, -1)
		testing.expect(t, !found)
	}
}

// The heron with a crate keeps every cell of the heron, in the colors of
// the heron: the crate adds cells and parts of its own, and changes none.
@(test)
the_heron_with_a_crate_keeps_the_heron :: proc(t: ^testing.T) {
	added := 0
	for row in 0 ..< MARK_GRID_SIZE {
		for column in 0 ..< MARK_GRID_SIZE {
			heron_letter := heron_rows[row][column]
			with_crate_letter := lexpkgs_heron_with_crate_rows[row][column]
			if heron_letter != '.' {
				testing.expectf(t, with_crate_letter == heron_letter, "the cell %d, %d of the heron is %c with the crate", column, row, with_crate_letter)
			} else if with_crate_letter != '.' {
				added += 1
				_, is_heron_part := part_of_letter(.Modus_Heron, with_crate_letter)
				testing.expectf(t, !is_heron_part, "the crate takes the letter %c of a part of the heron", with_crate_letter)
			}
		}
	}
	testing.expect(t, added > 0)
	for y in 0 ..< mark_size(4) {
		for x in 0 ..< mark_size(4) {
			heron_color, heron_covered := mark_pixel(.Modus_Heron, 4, x, y, .Smooth, true)
			with_crate_color, _ := mark_pixel(.Lexpkgs_Heron_With_Crate, 4, x, y, .Smooth, true)
			if heron_covered && heron_color != with_crate_color {
				testing.expectf(t, false, "the pixel %d, %d of the heron is 0x%06X, with the crate 0x%06X", x, y, heron_color, with_crate_color)
				return
			}
		}
	}
}

// The name "lexpkgs" has 43 columns and 9 rows: the l of one column, the
// stem of the k in the top rows, the tails of the p and the g in the bottom
// rows, each gap of 2 empty columns, nothing outside. The rows of a letter
// have one width, from 1 to the widest letter, and the widths and the gaps
// sum to the columns of the name.
@(test)
the_name_of_lexpkgs :: proc(t: ^testing.T) {
	lexpkgs_marks := [?]Mark{.Lexpkgs_Crates, .Lexpkgs_Heron_With_Crate}
	for which in lexpkgs_marks {
		width, height := name_size(which, 10)
		testing.expect_value(t, width, 430)
		testing.expect_value(t, height, 90)
		// The letters start at the columns 0 (l), 3 (e), 10 (x), 17 (p),
		// 24 (k), 31 (g) and 38 (s).
		testing.expect(t, name_cell_is_filled(which, 0, 0)) // The top of the l.
		testing.expect(t, name_cell_is_filled(which, 0, 6)) // The foot of the l.
		testing.expect(t, !name_cell_is_filled(which, 1, 4)) // The gap after the l.
		testing.expect(t, !name_cell_is_filled(which, 2, 4)) // The gap after the l.
		testing.expect(t, name_cell_is_filled(which, 3, 2)) // The top left of the e.
		testing.expect(t, name_cell_is_filled(which, 24, 0)) // The stem of the k.
		testing.expect(t, name_cell_is_filled(which, 17, 8)) // The tail of the p.
		testing.expect(t, name_cell_is_filled(which, 35, 7)) // The tail of the g.
		testing.expect(t, !name_cell_is_filled(which, 3, 8)) // The e has no tail.
		testing.expect(t, !name_cell_is_filled(which, 8, 2)) // The gap after the e.
		testing.expect(t, !name_cell_is_filled(which, 9, 2)) // The gap after the e.
		testing.expect(t, name_cell_is_filled(which, 42, 6)) // The bottom right of the s.
		testing.expect(t, !name_cell_is_filled(which, 43, 6))
		testing.expect(t, !name_cell_is_filled(which, 0, 9))
		testing.expect(t, !name_cell_is_filled(which, -1, 0))
		testing.expect(t, !name_cell_is_filled(which, 0, -1))
		_, covered := name_pixel(which, 1, 43, 6, false)
		testing.expect(t, !covered)
		_, covered = name_pixel(which, CELL_SIZE_LIMIT + 1, 2, 0, false)
		testing.expect(t, !covered)
		color: u32
		color, covered = name_pixel(which, 1, 0, 0, true) // The stem of the l.
		testing.expect(t, covered && color == BACKGROUND_DARK)
	}
	// The heron keeps its name of 7 rows.
	width, height := name_size(.Modus_Heron, 10)
	testing.expect(t, width == 330 && height == 70)
	columns := 0
	for letter, index in lexpkgs_name_letters {
		letter_width := len(letter[0])
		testing.expectf(t, letter_width >= 1 && letter_width <= NAME_LETTER_COLUMNS, "the letter %d is %d columns wide", index, letter_width)
		for row in letter {
			testing.expectf(t, len(row) == letter_width, "a row of the letter %d is %d columns wide, its first %d", index, len(row), letter_width)
		}
		columns += letter_width
	}
	columns += (LEXPKGS_NAME_LETTER_COUNT - 1) * NAME_GAP_COLUMNS
	testing.expect_value(t, columns, LEXPKGS_NAME_COLUMNS)
	// The letters of "modus" are all of the widest width, as its font needs.
	for letter in modus_name_letters {
		for row in letter {
			testing.expect_value(t, len(row), NAME_LETTER_COLUMNS)
		}
	}
}

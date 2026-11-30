# The mark of lexpkgs

## Purpose

lexpkgs is the catalog of libraries of modus: libraries built in a sandbox and published as modules that their content names. Its mark must read as a member of the family of modus and stay distinct from the heron. The data and the generator are those of the heron ([mark_pictures.md](mark_pictures.md)): the same grid of 24 by 24 square cells, the same colors of the parts, the same gradient of a part, the same variants, the same encoder.

lexpkgs has two marks, each a member of `mark.Mark`:

- **The main mark, `Lexpkgs_Crates`.** It stands for lexpkgs wherever one mark is shown: the header of the README, the icon, the favicon. It has no heron, so it does not compete with the mark of modus.
- **The secondary mark, `Lexpkgs_Heron_With_Crate`.** It is for a place that must say that lexpkgs comes from modus: a page or a post about the two projects together. It is never the icon of lexpkgs: at 24 pixels the crate is a small block near the head.

## Constraints

- The family: the colors of the parts of the heron, a gradient on each part, the water of the heron under the drawing, the eye as one flat color of the dark background.
- Rectangular forms. A crate is a rectangle with a lid; nothing is a rounded blob.
- The cells variant at one pixel for a cell (24 by 24) must read as the subject, on the dark and on the light background.
- The name "lexpkgs" is drawn under the mark in letters of square cells, as "modus" is.

## The two marks

**`Lexpkgs_Crates`: three crates stacked on the water.** Two crates stand on the water and a third stands on them, in the middle. Each crate is one part in a color of the heron: the kernel blue, the firmware purple, the boot program orange. Each has a pale lid one cell wider than its body on each side, in the color of the neck, and a handle: a slot of three cells in the flat color of the eye. The two bottom lids are apart by one cell, so that the three crates read as three. The water is the stepped water of the heron. A stack of crates says "packages kept together", and the colors and the water say "of modus".

**`Lexpkgs_Heron_With_Crate`: the heron of modus with a crate.** The cells of the heron are unchanged. A pale cord hangs from the middle of the beak, and a crate hangs from it: a pale lid, a body in the color of the crest, a handle in the color of the eye. The crate has the width of the beak and touches the right edge of the grid, as the beak does. It says "modus delivers the package".

## Refused forms

- **Three crates as flat blocks with a pale tape.** The first try for the crates: each crate a plain rectangle with a vertical stripe. At 24 pixels it reads as three colored blocks, or as flags; nothing says crate.
- **Three crates with lids that touch.** The two bottom lids met in one pale bar: at every size it reads as a shelf with boxes under it, not as two crates.
- **The crate in the beak, with a short cord and a lid wider than the crate.** The lid reached the edge of the grid and the crate looked cut there. A cord of one cell disappeared against the beak.
- **The crate on the back of the heron.** The lid meets the neck, and at 24 pixels the crate reads as a hat or a pot on the body, not as a load.
- **A crate seen from above, in three faces.** Not drawn: a cube in cells is mostly lines at an angle, against the rectangular forms of the family.
- **The l as a stem in the middle of a letter of 5 columns.** The gap from the l to the e was 4 columns, two more than every other gap, and the word read as "l expkgs".
- **The l with a bar at the top or a foot.** With a bar it read as a 1; with a foot to the right, as an L.

## Subtle points

- **The parts of the heron keep their boxes in the heron with a crate.** The box of a part is computed from the rows; the crate adds new letters only, so every cell of the heron has the color that it has in the mark of modus.
- **The handle has the flat color of the eye.** On the dark background it shows the background, as the eye does; on the light one it is a dark slot.
- **The name has 9 rows.** The tails of the p and the g go under the letters; "modus" has no tail, so it keeps 7.
- **The l is one column wide.** Each letter takes the width of its rows, and every pair of letters has the same gap of 2 columns. The name is 43 columns: at cells of 15 it is 645 pixels wide, near the 660 of "modus" at cells of 20. The letters of "modus" stay 5 columns wide, as its font file needs.

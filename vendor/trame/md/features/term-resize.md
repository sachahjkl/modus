# A terminal's grid when its box moves

A window or a panel resized fast moves the grid's box at every frame. The grid stays where it is: anchored at the box's
top left, its cells of one size, its columns and rows unchanged, until the box rests. Then it takes the box's size once,
and the program behind it is told that size once. Seen in Tower before (2026-12-03): a shell resized fast shook by a few
pixels at every frame and its lines folded and unfolded, "not anchored".

## Decisions

- **Anchored at the top left, not centered.** The cells start at `Style.pad` from the box's top left; what the whole
  cells leave goes to the right and under the last row. Centered, the grid moved by half of every pixel the box took or
  gave, and by half a cell when a column came or went: at each frame of a drag. A terminal's text is read from its top
  left; every other terminal leaves its band at the right and the bottom.
- **The size follows the box at rest** (`REST_MS`, 150 ms without a new box size or zoom), as the zoom already did. Each
  new number of columns makes the emulator wrap every row of the scrollback again and the shell paint its screen again:
  at every frame of a drag, that is the lines folding and unfolding. While the box moves, the grid keeps its cells: a
  larger box shows a wider band, a smaller one clips the last columns and rows (the box clips).
- **The first size is at once.** A grid not laid out yet (`fitted` false) takes its box's size in its first build: a
  shell starts at the size it will have.
- **The band is the screen's own background.** The widget paints its whole box with the picture's background
  (`Picture.background`, which the program in the shell may set), not the program's `Style.background`: the band the
  cells leave, and a box larger than the grid while it moves, look like more of the screen, never like a frame around
  it. `Style.background` is painted only until the first picture.
- **One rest for the box and the zoom.** Both are "the room changed": one clock (`moved_ms`), one wake at its end.
- **The window prepares cell widths.** The grid measures the regular and bold faces through the window's text cache.
  If a face is missing, a worker resolves it and the next build uses the result.

## Refused

- **Centered with whole-cell steps** (round the band to even pixels): the grid still jumps by half a cell at each new
  column.
- **The new size at each frame, the program told at rest** (Tower's own rule before): the emulator still wraps the
  scrollback at each frame, which is the folding seen.
- **The old picture scaled to the new box**: text stretched, the "squish" itself.

# The wrap of a line of a terminal

A terminal keeps the lines that a process writes. A line can be wider than the window: the console breaks its own output at the width of its tables (`WINDOW_COLUMNS`), and a window can be narrower than that after a resize; another process writes lines of any length. This file records how a terminal shows such a line, and why.

## The purpose

- Each character of a line is on the screen at some place of the view: a reader never loses the end of a line to the right edge.
- A resize shows the same lines at the new width, at the next view, with no work on the lines that the window does not show.
- The place in the lines (the view held at a line, the scroll bar, Page Up and Page Down) stays correct when one line takes several rows.

## The chosen form

**A line flows over rows, as the edit line does.** The view lays out the characters of a line with the flow of `internal:terminal/wide_cells` (`flow_place`) at the columns in force: a line takes as many rows as its characters need, an empty line takes one row, and a line of exactly the columns takes one row. A wide character that finds one column left starts the next row, and that column stays empty, so no half of a glyph is alone at the edge. A mark of no width takes no cell. A grid of one column draws a wide character in its one cell.

**The terminal keeps lines, never rows.** The rows of a line are computed at each view from its runs and the columns. A resize changes the columns; the next view lays the lines out again. Nothing is laid out at the resize itself, and no stored row goes stale.

**The flow of each line is kept, and goes on.** `line_rows` keeps, for each line that a view walks, the flow at the end of the runs that it counted, with the columns and the count of runs. A run never changes after the terminal keeps it, and only the line that the process writes gains runs, so the next view goes on from that flow: the rows of a long line that grows are not counted again from its first byte at each frame. A change of the columns, or another line at the same place, starts the flow again. One view walks at most `ROWS_LIMIT` consecutive lines back from its end and as many forward from its top, so `LINE_FLOW_COUNT`, a power of two above `ROWS_LIMIT`, gives each line of one walk its own place.

**The place of the view is a line.** A held view starts at the first row of its line (`request.top`, `view.top`). The view that follows ends at the last row: the edit line and the free row under it, and above them the last rows of the text. Its first row can be inside a line that wraps; the rows of that line above the view are not shown. A held view whose rows reach the end before the view is full is the view that follows, as before the wrap.

**Each move is counted in rows, then given as a line.** The reader owns the lines, so it computes in each view the lines that the drawer needs to move:

- `view.follow_line`: the first line of the longest run of whole lines at the end that fits in the rows of the view. A move to it or past it follows the last lines. The scroll bar counts lines, and its end is this line, so the thumb reaches its end when the last line is in view, wrapped or not.
- `view.page_up_line`: the first line whose rows, with those of the lines up to the top of the view, fill the view less one row. Page Up moves there.
- Page Down moves the last line of the view to its top: `view.text_lines` less one, one line at least. The status says the lines of the text that the view shows, whole or in part.

With no line that wraps, each of these is the count of lines of before: a page is the rows less one, and the view follows from the count less the rows.

## The refused forms

- **A cut at the last column with a mark.** The terminal ended a line that did not fit with `>` in reverse at the last column. The rest of the line was on no row: a long path, a long error sentence or the line of a process that writes no breaks lost its end, and a narrow window lost the end of each console table. Each terminal of other systems wraps; a mark asks the reader to widen the window to read a line.
- **Rows stored with the lines.** A resize would lay out each kept line again (up to `LINE_CAPACITY` lines) before the next picture, and the areas would hold the rows twice. The view lays out only the lines that it shows.
- **A place of the view in rows from the start.** The count of rows above a line changes at each resize and depends on each line before it: the place would need each line laid out again. A line is a place that a resize keeps.
- **A place of a line and a row inside it for a held view.** It shows the middle rows of a line taller than the view while the view is held. It costs a second number in the request, the moves of the scroll bar and of the keys inside a line, and the log of the place in two numbers; no line of the console and of the processes of today is taller than a view. The view that follows shows the last rows of such a line.

## The subtle points

- **A long line at the top of the view that follows.** The fill lays out such a line from its first byte to its last row in view. A line has at most `LINE_RUNS` runs of `RUN_LIMIT` bytes (256 KiB): that is the most work of one view, and only for that one line.
- **A line whose runs the areas lost** takes one empty row, as before.
- **The edit line and its hint are not lines of the text**: they keep their own flow, and the completion list opens at the row of the edit line that the view found.

## The state

Built: the flow of the lines with its kept flows, the view that follows from a row inside a line, the moves in rows, and the host tests of the edges (an empty line, a line of the columns, the columns and one, a line of many rows, a wide character at the edge, a resize narrower then wider, a line that grows, a lost line, the longest line at one column).

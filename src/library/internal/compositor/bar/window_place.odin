package bar

import "modus:graphics"

// The places of the windows on the screen. The compositor moves the windows;
// these procedures hold no state, so a host test checks each edge.
//
// A window goes where the input puts it, to the pixel: a place that moved
// under the pointer would be a place that the principal did not choose.
// Wherever the input puts it, a part of its title stays on the screen: the
// input can always take it again, and bring its close button back. Without
// that part, a window that went past an edge could never come back: the
// menu of the windows only brings a window to the front.

TITLE_KEPT :: graphics.GAP // The pixels of the title that stay on the screen, at least.

// The frame of a window, around its surface: the compositor draws it.
Window_Frame :: struct {
	outer_width:  int, // The surface and the two borders.
	border:       int, // The border on each side, in pixels.
	close_size:   int, // The close button, at the right end of the title.
	title_height: int, // The height of the title bar.
}

// window_place_kept gives the place nearest to (x, y) where TITLE_KEPT
// pixels of the title are in the work area (work_box): the screen less the
// bar, at each edge of the bar:
//   - at the left, the end of the title (before the close button) is
//     TITLE_KEPT or more into the work area, so the close button is there too;
//   - at the right, the start of the title is TITLE_KEPT before its edge;
//   - at the top, the title is in the work area;
//   - at the bottom, TITLE_KEPT lines of the title are in the work area.
// On a work area too small for two bounds, the bound of the left or of the
// top wins: the start of the title stays in it.
window_place_kept :: proc "contextless" (x, y: int, frame: Window_Frame, work: Box) -> (kept_x, kept_y: int) {
	title_width := max(frame.outer_width - frame.border - frame.close_size, 0)
	left_bound := work.x + TITLE_KEPT - title_width
	right_bound := work.x + work.width - TITLE_KEPT
	top_bound := work.y
	bottom_bound := work.y + work.height - TITLE_KEPT
	kept_x = max(min(x, right_bound), left_bound)
	kept_y = max(min(y, bottom_bound), top_bound)
	return
}

// dragged_window_place gives the place of a window that the input drags: the
// pointer is at (pointer_x, pointer_y) and holds the window at (held_x,
// held_y) from its corner. The place is the point under the pointer, kept in
// the work area.
dragged_window_place :: proc "contextless" (pointer_x, pointer_y, held_x, held_y: int, frame: Window_Frame, work: Box) -> (x, y: int) {
	return window_place_kept(pointer_x - held_x, pointer_y - held_y, frame, work)
}

// window_place_after_bar_move gives the place of a window that is not
// maximized when the bar moves to another edge and the work area goes from
// before to after: the window moves by the shift of the corner of the work
// area, so the whole layout of the windows follows it (a window at the old
// corner lands at the new one), then is moved into the work area when it
// fits there, by the rule of a new window (new_window_place): a window
// larger than the work area keeps its close button on the screen.
window_place_after_bar_move :: proc "contextless" (x, y: int, frame: Window_Frame, surface_height: int, before, after: Box) -> (moved_x, moved_y: int) {
	return new_window_place(x + after.x - before.x, y + after.y - before.y, frame, surface_height, after)
}

// new_window_place gives the place of a new window from the place that the
// compositor chose for it: the whole window in the work area when it fits.
// A window wider than the work area puts the right end of its title at the
// right of the work area: its close button is on the screen at once, and a
// drag shows its left part. A window higher than the work area starts at
// its top.
new_window_place :: proc "contextless" (x, y: int, frame: Window_Frame, surface_height: int, work: Box) -> (placed_x, placed_y: int) {
	work_right := work.x + work.width
	placed_x = max(min(x, work_right - frame.outer_width), work.x)
	if frame.outer_width > work.width {
		placed_x = work_right - frame.outer_width
	}
	outer_height := surface_height + frame.title_height + frame.border
	placed_y = max(min(y, work.y + work.height - outer_height), work.y)
	return window_place_kept(placed_x, placed_y, frame, work)
}

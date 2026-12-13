# A window that scrolls when it does not fit the work area

## Purpose

At a large scale the work area is small: 960 × 508 logical pixels at 2 on the reference screen, under a bar of 32. A window whose least size, or whose fixed size, is larger could not be shown whole, and a part of it was out of reach. Each window now gets a surface of at most the work area, and a window whose layout is larger than its surface scrolls it: the principal reaches each part of each window at each scale, with the pointer, the wheel and the keys.

## Constraints

- **The budget of a window counts its surface at its stated size at the largest scale** ([desktop_to_browser.md](desktop_to_browser.md), "The reference screen", rule 1). A surface larger than the work area passes the screen in pixels: no window may hold one.
- **The layout of a window is its own.** A least size says what the texts of the window need; a fixed window places its elements with constants. Neither may be broken to fit a surface.
- **The drawing module is a border with a versioned export.** Its canvas shape has no origin, and a change of it is a change of each caller.
- **One path for every window of the interface package.** A process that builds its frames with the window layer adds no code; a process that reads its events itself adds one call for each event ("A process that reads its events").

## The chosen form

**Two sizes for one window.** `display.Window` keeps the layout size (`width`, `height`), which a process reads to lay out, as before, and the view (`view_width`, `view_height`): the logical size of its surface. They differ only when the compositor clamped the window below its least size, or clamped a fixed window. `display.layout_size_of` (a pure procedure with host tests) gives the layout from the view: a fixed window keeps the size that it opened with; a resizable one takes the larger of the view and its least size.

**The compositor clamps.** It keeps for each window the size that the window opened with or that the principal asked last (`wanted`), and asks, with `Resized`, the size that fits the work area: `bar.window_fit` gives at most the room under the bar on each axis, with no floor at the least size, and moves the window onto the screen. It asks at the creation of the surface (for a window that made its surface at another scale, once it shows its surface of the scale in force: a window between two surfaces declines each request), at each change of the work area, and at each size that the principal asks. A clamp that ends with no new surface, refused or declined, is asked again when its request ends, at most `CLAMP_ASKS_MOST` (3) times in a row: a process that declines each one, as one that never takes `Resized`, keeps its larger surface, and the compositor does not ask it without end. A fixed window gets that `Resized` too: it is a clamp, not a choice of the principal. A resizable window answers it with `Surface_Resize`, checked as each answer is: exactly the size asked (`bar.surface_resize_refusal`), with no check of the least size, since the compositor itself chose the size. A fixed window answers it with a release and an offer at the clamped size, so it holds one surface at a time ([window_resize.md](window_resize.md), "The clamp of a fixed window"). Each path asks with the size before the cut, and the cut is made at one place (`bar.size_request_of`, a pure procedure with host tests), which gives the size asked and the size that the window wants once it takes the request: the size before the cut. A fit to a new work area starts from the wanted size, never from the cut size, so when the work area grows again, the window gets back its wanted size ([window_resize.md](window_resize.md), "The fit at a new scale"): settings, which wants 560 × 688, takes 560 × 482 at 2 and 560 × 688 again back at 1.25.

**The window layer scrolls.** When the layout is larger than the view, `interface` builds the frame in the coordinates of the layout, as each process does today, and then moves each record of the frame by the scroll (`draw_record.record_moved`, a pure procedure with host tests that moves the box and each place in the fields of each kind: the cell of a pattern, the points of a gradient, the origin of a text, the points of a path). The drawing module draws the moved table as any table. A record that the move would take past the coordinate limit draws nothing in its place (`draw_record.record_hidden`): a push keeps its kind with an empty box, so the order of the clips stays whole. The pointer moves the other way: the input of the frame is in the coordinates of the layout. Each axis that does not fit gets a scroll bar of the package at the edge of the view. The bars are drawn at the end of the frame, after the frame's clips are closed, in the coordinates of the view and at the scroll of this frame: they never move, and they take the input after each view inside the window, so an inner view under the pointer takes the wheel first. While the pointer is over a bar strip, the elements of the frame see it nowhere (`WINDOW_POINTER_AWAY`): an element under the bar takes no press, no hover and no wheel.

**A new surface draws whole.** The window layer compares the surface serial of the window at each frame that begins: a new surface (a resize, a clamp, a rescale) has no picture known, so the frame draws whole, whichever loop read the event. A fixed window takes its clamp in `display.next_event`, so a process that reads its events with no window layer gets its whole frame too.

**The keys and the focus.** PageUp and PageDown move a window that scrolls by its view, less one line. After each frame the box of the element with the focus is known: the scroll that brings it into the view, with a gap, is the scroll of the next frame (`interface.window_scroll_to_show`), so Tab reaches each element of a window that does not fit. The scroll is clamped to the layout at each frame (`interface.window_scroll_clamp`), so a larger view never shows a part past the end.

**The facts.** A window that starts to scroll writes `interface: <window>: the layout of <w>x<h> scrolls in a view of <w>x<h>`, one line when the focus moves the view, and one line for each page key (`interface: <window>: the keys move the view to <x>,<y>`): a machine test reads them.

**A tile bounds the view.** A tile can be narrower than the work area.
For a tiled window, clamp the surface to the tile before the client
applies its least layout size. Otherwise the compositor clips the
surface and the client sees no reason to draw a scroll bar. Floating
windows still use their declared limits for a drag.

## A process that reads its events

A process that reads its events itself reads them with `interface.window_next_event` in place of `display.next_event`: each event goes first to the scroll of the window (`interface.window_scroll_event`), so no loop can forget it and leave the bars of its window inert. The process says which pointer events its frames take (`interface.Pointer_Input`): `Scroll_Only`, the default, for a window whose elements take no pointer (`budget`, `monitor`, `net`): the pointer goes to the input of the next frame only while the layout scrolls, where the bars take it, so a window that fits shows no hover and takes no press that it never took; `Every_Event` for a process whose frames take the pointer (`tally`, `terminal`, `manual`), in place of its own `input_add`. PageUp and PageDown go to the input only while the layout scrolls. A pointer event comes in the coordinates of the layout; over a bar its place is `WINDOW_POINTER_AWAY`, which no element reaches. A process that draws only when its own state changes also draws when `interface.window_scroll_frame_take` says that the scroll needs a frame (a wheel, a press, a release, a lit or held bar, a page key); a process that waits for a fixed time breaks its wait then. `interface.window_layout_point` gives the place in the layout of one place of the view.

**A drag over a bar.** A press over a bar starts a drag of the bar. A press in the layout, of any button, starts a drag of the process, which stays in the layout over a bar to the event that releases its last button: a stroke or a selection follows the pointer to the edge, and its release ends it where the pointer left it. A process that needs to know which events are the bar's (`paint`, `notes`, `edit`) calls `window_scroll_event` itself and skips each event with `in_layout` false: no drag of its own is active then.

**A window that draws with no window layer** (`interface_through_module` draws through the exports of the drawing module) has no scroll: its fixed size, 816 × 336, fits the work area at each scale.

**A hand picture.** A process that draws its pixels by hand shows its picture as one record (hand_picture.odin), which the move moves. The frame that shows it draws the bars and takes the scroll. A process that reads no event itself calls `interface.hand_picture_events`, or `interface.hand_picture_wait_until` in place of a sleep: they give each event to the scroll, and show the picture again at the new scroll, with the pixels that the process drew. A process that builds a frame of elements into its hand picture (`window_frame_end_into_picture`) keeps one scroll for both: that frame takes the page keys and the focus, and gives its scroll and the pointer that no element took to the show; the show gives back the scroll that its bars set.

## Refused forms

- **A budget that counts a second surface for the clamp.** About 3 000 pages more for each window that a clamp can reach at 2, on machines of 1 GiB: the clamp of a fixed window holds one surface at a time instead ([window_resize.md](window_resize.md), "The clamp of a fixed window").

- **An origin in the shape of the canvas of the drawing module.** One field, and the execution has the origin already; but the export is versioned, and the change reaches each process that draws through the module and the compositor. The move of the records costs one pass over the table of a frame that scrolls, and none for a window that fits.
- **A scroll in each process.** Settings has one, through its layout tree. Each fixed window would need its own, with its own bar and keys, as each process had its own scroll bar before the scroll bar had one form.
- **A surface larger than the work area, cut by the compositor.** The budget pays the surface at its stated size at the largest scale; a maximized window at 1.25 moved to 2 needs about 9 500 pages, which its budget does not pay. The compositor would also show a part that no input reaches.
- **The least size lowered to the work area.** The texts of the window would be cut, or wrapped past the window, and a fixed window has no least size to lower.
- **A clamp only at a change of the scale.** A window opened at 2 had its declared size, larger than the work area: the clamp is at each path that gives a window a size.

## Subtle points

- **A short tile tests the real window without remote calls.** The opt-in
  `remote_window` machine test splits the console vertically before it starts
  `remote`. The tile is shorter than the minimum layout. Page Down and Page Up
  must move the window view after focus leaves and returns. The connection
  list stays empty. Its own scroll bar has a separate host test. The network
  service gets its adapter from the isolated machine peer so that the normal
  service can open its endpoint without access to an external network.

- **A fixed window takes the clamp in `display.next_event`.** Its `Resized` is always a clamp, and its layout keeps its size, so the answer needs no choice of the process: display releases its surface and offers the surface of the view itself, and a process whose loop reads its events with no window layer (`monitor` and `log` did) takes the clamp too. A resizable process that does not answer keeps its size: the next present declines the request, as for each request, and the compositor asks the clamp again, at most `CLAMP_ASKS_MOST` times in a row.
- **PageUp and PageDown that no element took go to the window view.** An element with the focus that takes them, as a list, keeps them: the window view takes them at the end of the frame, after each element.
- **The places that a window writes in its log** (`interface: <window>: the element ... at x,y`) are in the coordinates of the layout. A machine test that clicks an element of a window that scrolls takes the scroll into account, or uses the keys.

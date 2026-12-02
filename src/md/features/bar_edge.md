# The edge of the bar

## Purpose

The principal chooses the edge of the screen that holds the bar of the desktop: the top, the bottom, the left or the right (`desktop_shell.Bar_Position`, through the setter `compositor.set(bar_edge = .left)`, the right-click menu of the desktop, the quick action of the start menu or the tile of the control center). The edge is a setting of the role Display: the compositor keeps it in the store of its role, so a restart of the compositor and a module that the plan puts in its place keep it ([module_settings.md](module_settings.md), "The role store"). The whole bar moves: its surface, the heron button, the button of the windows, the window plates, the tray with its marks, and the clock. The look of each part is in [desktop_shell_look.md](desktop_shell_look.md).

At the top or the bottom, the bar is a row. At the left or the right, it is a column: a second layout of each part, not the row turned. Each menu and each card that the bar opens opens away from the bar: down from a row at the top, up from a row at the bottom, beside a column. The windows live in the work area: the screen less the bar.

## Constraints

- **A press lands on what the eye sees.** The compositor draws the bar and tests a press against it, and the modus tool clicks it in the machine test. The three read one table of places.
- **A bar at the top keeps each place that it had.** The machine test clicks the buttons, the lines of the menus, the clock and the close buttons of the windows at fixed places.
- **A place on a closed set.** The edge is an enum, and each `switch` on it is whole.
- **A text fits its box.** A column is narrower than a plate of the row: a name is cut to its room on a whole character, as a name of a plate of the row (`interface.text_fit`), and a mark or a pill that has a short form or an icon shows it ([docs/DESIGN.md](../../../docs/DESIGN.md), "Background and bar").

## The chosen form

**The edge is a field of the layout of the bar.** `bar.Layout` holds the measured width of the widest name of the start menu, the edge (`bar.Edge`: `Top`, `Bottom`, `Left` or `Right`) and the logical size of the screen. The zero value of the layout is a bar at the top, so a reader that knows only the widths (the modus tool) gets the places of a bar at the top. Every place of the package comes from the layout: the box of the bar (`box`), the work area (`work_box`), the buttons, the divider, the plates, the tray, the clock, the menus and the cards. The compositor sets the edge at one place (`bar_layout_update`), when the setting or the size of the screen changes, and damages the old and the new places.

**The setting and the place are two types.** `desktop_shell.Bar_Position` is the setting of the contract: its values cross the border of the export `set` and of the role store, and start at 1, so the word 0 names no edge. `bar.Edge` is the place that the compositor draws: its zero member is the top, so the zero value of the layout is a bar at the top. The two have the same members, and `bar_edge_of` maps one to the other with a whole `switch`.

**The column has one width: `SIDE_WIDTH`, 136 pixels.** It comes from its plates: a plate holds its padding (8), its icon (16), the gap (8), a name of `SIDE_NAME_CHARACTERS` cells (9 × 8 = 72), the count of the windows (16) and its padding (8), 128 pixels, and the column adds 4 pixels on each side. Each term is a spacing token or a multiple of one. The number of characters is a plan value: measured on the names of the start menu in B612, 49 of the 61 names fit 9 cells, among them each name of 9 characters or fewer, and a cell is the widest character of the font of the cells, so such a name fits in both fonts. The next names that would fit whole have 12 characters and more: they widen the work area for few names. A longer name is cut to its plate. The date of the clock (80 pixels) and the heron button with the button of the windows (4 + 44 + 4 + 28 = 80 pixels) fit in it. The column does not grow with a long title: a width that follows the titles moves the work area and each maximized window at each new window.

**The parts of the column, from its top.**

- The heron button and the button of the windows, side by side, at the places that they have in a row at the top, moved by the left of the column.
- The divider: a horizontal groove under the buttons.
- The window plates, one under the other, each as wide as the column less 4 pixels on each side, 28 pixels high. A plate shows its icon, then its name cut to its room on a whole character (`interface.text_fit`), then the count of its windows.
- From the foot of the column up: the clock in two lines (the date, then the time of day; the time since the start alone when the system has no date), a horizontal hairline, the button of the control center and the button of the notifications side by side, then each mark (the viewer, the assistive holders, the pointer lock, and the wide grant mark) and each pill of the tray, one row each. A mark or a pill whose text does not fit the column shows its short form or its icon alone, by the rule of a row with no room.
- The plates stop before the last row of the tray: they give way to the marks, as in a row.

**One run of the tray, in both forms.** `tray_end` gives the place along the bar where the tray, from the clock, ends after its buttons; `tray_item` places the next item of the tray before an end, and gives its place on the screen and the place where it starts along the bar; `tray_room` gives the widest item that fits before the first plate. In a row a place along the bar is a column of pixels and an item goes to its left; in a column it is a line of pixels and an item goes above it. The marks and the pills of the compositor call these three, so they have one code for both forms.

**A menu opens away from the bar.** `menu_corner` gives the corner of a menu or a card of a size at its button: under a row at the top, over a row at the bottom, never above the screen; beside a column, clamped vertically into the screen so tall popups never clip off the bottom. A card of the tray opens with its far edge on the far edge of its button: its right edge in a row, its bottom edge beside a column, so the card of the clock at the foot of the column stays on the screen. The start menu keeps its two panes and its order of names at each edge. The menu of the windows over a row at the bottom puts its first line next to the bar and the next ones above it; beside a column, it goes down from its button as under a row at the top. A line then has its place with no count of the windows, so `windows_line` and `windows_line_center` keep their arguments.

**The viewer popover of the remote display is moved, not laid out again.** Its package gives its places under a row at the top; the compositor moves the card by one shift (`capture_popover_shift`), across and along the screen, and moves the point of a press back by the same shift before the test.

**The work area is a rectangle.** `desktop_layout.Work_Area` is the rectangle of the screen that the bar does not cover. A snap zone, the maximized window and the corner of the notifications are inside it. The compositor sends its size to each window (`Work_Area`), places a new window in it (`bar.new_window_free_place`, `bar.new_window_place`), and keeps a dragged window by it (`bar.window_place_kept`): a part of the title of one gap stays in the work area, so the bar never covers the last part of a title that the pointer can take. 

**The windows move with the work area.** Each window stores its explicit `snap_zone` (cleared on drag, resize, or unmaximize) rather than inferring snap state by exact pixel equality, because cell-quantized windows such as `terminal` round their snapped dimensions. At a change of the edge, a maximized window updates its saved restore position with `bar.window_place_after_bar_move` (so unmaximizing never puts it under a Left bar) and takes the new work area, and a snapped window takes its half of the new work area; if a resize request is already in flight, a deferred refit flag refits the window when the answer arrives instead of shifting it as floating. Each floating window moves by the shift of the corner of the work area, into it when it fits (`bar.window_place_after_bar_move`).

**The quick action and the tile move the bar to the next edge.** The order is the order of the members: the top, the bottom, the left, the right, then the top again. The menu of the desktop names each edge, and disables the edge that holds the bar.

## Refused forms

- **An offset added at each draw call of the compositor.** Each consumer then adds it again, and one that forgets draws a button where no press lands.
- **`Bar_Position` in the layout.** Its zero names no member, and the zero value of the layout must be a bar at the top for a reader that knows only the widths.
- **The row turned by a quarter.** The text of a plate would run down the screen, the clock would read from the bottom up, and the plates of 160 pixels would make the column as wide as a plate. A column is a second layout of each part.
- **A column of icons only, 48 pixels wide.** The names of the windows and the date go: two plates of two modules with one icon are then equal, and the clock needs a card to say the day.
- **A column as narrow as the date of the clock, 96 pixels.** A plate then holds 6 characters of B612: "monitor", "console" and "settings" are cut.
- **A window that keeps only a part of its title in the work area when the bar moves.** The column then covers the left edge and the title of each window at the left of the screen: the rule of a drag is a bound for the pointer, not a place for the windows that the principal did not move.
- **Inferring snap state from exact pixel rectangle equality.** Cell-quantized windows such as `terminal` do not match the exact half-screen pixel rectangle, so moving the bar loses their snap zone.
- **A column as wide as the widest title.** The work area and each maximized window move at each new window.
- **A left and a right that the compositor draws at the top.** A setting that the screen does not follow tells the principal something false.
- **The windows menu in its order over a row at the bottom.** Each line then moves when a window opens, and each caller of `windows_line` needs the count.
- **A work area as the screen less a band of `bar_height` at the top.** Each reader then adds the edge again, as the snap zones did, and a bar at a side has no such band.

## State

Built: the four edges, the menus, the cards, the popovers and the context menu of the desktop; the work area at each edge.

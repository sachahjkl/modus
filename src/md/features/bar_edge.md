# The edge of the bar

## Purpose

The principal chooses the edge of the screen that holds the bar of the desktop: the top, or the bottom (`desktop_shell.Bar_Position`, through the setter `compositor.set(bar_edge = .bottom)`, the right-click menu of the desktop, the menu of the bar or the tile of the control center). The edge is a setting of the role Display: the compositor keeps it in the store of its role, so a restart of the compositor and a module that the plan puts in its place keep it ([module_settings.md](module_settings.md), "The role store"). The whole bar moves: its surface, the heron button, the button of the windows, the window plates, the tray with the mark of a viewer, and the clock. The look of each part is in [desktop_shell_look.md](desktop_shell_look.md). Each menu and each popover that the bar opens opens away from the edge: down from a bar at the top, up from a bar at the bottom.

## Constraints

- **A press lands on what the eye sees.** The compositor draws the bar and tests a press against it, and the modus tool clicks it in the machine test. The three read one table of places.
- **A bar at the top keeps each place that it had.** The machine test clicks the buttons, the lines of the menus, the clock and the close buttons of the windows at fixed places.
- **A place on a closed set.** The edge is an enum, and each `switch` on it is whole.

## The chosen form

**The edge is a field of the layout of the bar.** `bar.Layout` holds the measured width of the widest name of the start menu, and also the edge (`bar.Edge`: `Top` or `Bottom`) and the logical height of the screen. The zero value of the layout is a bar at the top, so a reader that knows only the widths (the modus tool) gets the places of a bar at the top. Every place of the package (`button`, `menu`, `line`, `action_line`, `windows_button`, `windows_menu`, `windows_line`, `plate`, `mark_y`) comes from `top(layout)` and `menu_top(layout, height)`. The compositor sets the edge at one place (`bar_layout_update`), when the setting or the size of the screen changes, and damages the old and the new places.

**The setting and the place are two types.** `desktop_shell.Bar_Position` is the setting of the contract: its values cross the border of the export `set` and of the role store, and start at 1, so the word 0 names no edge. `bar.Edge` is the place that the compositor draws: its zero member is the top, so the zero value of the layout is a bar at the top. The two have the same members, and `bar_edge_of` maps one to the other with a whole `switch`.

**The setting offers only the edges that the compositor draws.** The top and the bottom. A word of the left or the right is refused at the border of `set`, as any word that names no member.

**A menu opens away from the edge.** `menu_top` gives `HEIGHT` under a bar at the top, and `top - height` over a bar at the bottom, never above the screen. The start menu keeps its two panes and its order of names in both. The menu of the windows over a bar at the bottom puts its first line next to the bar and the next ones above it: a line then has its place with no count of the windows, as under a bar at the top, so `windows_line` and `windows_line_center` keep their arguments.

**The viewer popover of the remote display is moved, not laid out again.** Its package gives its places under a bar at the top; the compositor moves the card up by one vertical shift when the bar is at the bottom, and moves the point of a press down by the same shift before the test.

## Refused forms

- **An offset added at each draw call of the compositor.** Each consumer then adds it again, and one that forgets draws a button where no press lands.
- **`Bar_Position` in the layout.** Its zero names no member, and the zero value of the layout must be a bar at the top for a reader that knows only the widths.
- **The left and the right in the setting before a vertical bar exists.** The compositor drew them at the top: a setting that the screen does not follow tells the principal something false. A vertical bar is not one more edge of this layout. Each place of the package is a row: the plates of 160 pixels with a title, the tray and its pills, the clock, the menus that open down or up, and the work area of the maximize and of the snap, which keeps a band at the top or the bottom only. A vertical bar is a second layout of each of them, which [ROADMAP.md](../../../ROADMAP.md) plans; the members come back with it.
- **The windows menu in its order over a bar at the bottom.** Each line then moves when a window opens, and each caller of `windows_line` needs the count.

## State

Built: the top and the bottom, the menus, the popovers and the context menu of the desktop; the setting refuses the left and the right. Left: a vertical bar.

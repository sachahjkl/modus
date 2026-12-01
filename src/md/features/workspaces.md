# Workspaces

A workspace is a group of windows that the desktop shows together. The desktop shows one workspace at a time. The windows of the other workspaces keep their places, their sizes and their processes, and the screen does not show them.

## Purpose

A principal who works on two tasks keeps the windows of each task apart. One key changes the whole desktop, and gives the focus back to the window that had it on that workspace.

## Constraints

- **A window that the screen does not show takes no input.** The principal types for the window that the eye sees. The draw, the hit test of a press, the edges of a resize, the keys and the pointer skip a window of another workspace, as they skip a minimized window.
- **The lists of the desktop list what the eye can reach.** The menu of the windows, the plates of the bar, the preview of a group, the window switcher and the place of a new window read the windows of the shown workspace only.
- **The focus is the window in front.** The compositor has one rule of the focus: the last window of `order`, when the screen shows it. A workspace must not add a second rule.
- **No refusal past an inline table.** The compositor holds `CLIENT_CAPACITY` windows; each of them has a workspace.

## The chosen form

**The workspace is a field of the window.** `Client.workspace` is a `bar.Workspace`, a closed enum of four members, and the compositor keeps the shown workspace in one variable. A window opens on the shown workspace. Each reader calls one of two tests: `window_shown` (on the shown workspace and not minimized) or `window_listed` (made, and on the shown workspace).

**The order holds the focus of each workspace.** A switch moves the windows of the shown workspace above the others in `order`, and keeps the order inside each group (`bar.workspace_order`, a stable partition with host tests). The last window of the shown workspace is then the last of `order`. So the window that had the focus when the principal left a workspace has it again, with no table of the focus for each workspace. With no window shown, the last of `order` is a window that the screen does not show: the keys go to no window, as with every window minimized.

**A window that comes to the front shows its workspace.** `raise` of a window of another workspace shows that workspace first. The palette lists the windows of each workspace, so its entry of a window reaches it across the workspaces.

**A move follows the window.** Control+Alt+Shift with a digit, or an entry "Move to workspace N" of the menu of a title bar, moves a window to another workspace, shows that workspace and brings the window to its front. The principal sees where the window went, and the window keeps the focus.

**The keys.** Control+Shift+1 to Control+Shift+4 show a workspace. Control+Alt+Shift+1 to Control+Alt+Shift+4 move the window in front. Alt+Space opens the menu of the title bar of the window in front, so each act of that menu has a key too ([accessibility.md](accessibility.md)).

**The heading of the menu of the windows names the shown workspace**, beside the count of its windows. The principal sees which workspace the screen shows, with no new part in the bar.

**Four workspaces.** A plan value: the four digits that the left hand reaches with Control and Shift. The count is the count of the members of the enum, so a fifth workspace is one member more.

## Refused forms

- **The table of the workspaces in `desktop_layout`.** It kept a second list of the windows, with 64 entries for 128 windows: a window past the 64th had no workspace. It also kept the focus of each workspace in a second place, which `order` already holds.
- **A move that keeps the shown workspace.** The window then leaves the screen with no sign of where it went, and the focus goes to a window that the principal did not choose.
- **A workspace as a minimized state.** A minimized window is on its workspace and its plate shows it; a window of another workspace has no plate. One flag for both would restore a window of another workspace from its plate.
- **The windows of every workspace in the menu of the windows.** A press on a line then changes the workspace, which the principal did not ask for.

## Subtle points

- **A switch while a drag holds a window is refused**, with a line on the log. The drag would go on with a window that the screen does not show. A mode of the arrow keys (Control+Shift+F7 or F8) ends at a switch and keeps what it did, as a press of the pointer does: `raise` from the palette or the control center can switch while it is active. The bar gives back the focus of the keys.
- **A restore with no raise makes the order again.** A minimized window goes to the back of `order`, behind the windows of the other workspaces. "Restore minimized" clears the flags of the shown workspace and then runs the partition, so the window in front is a window that shows; with no partition, the last of `order` is a window of another workspace, and the keys go to no window.
- **`raise` gives false when it cannot show the workspace of its window.** Its callers then write no fact and send no event of a window in front.
- **A switch closes what names a window**: the menu of a window, the preview of a group and the card of the switcher. It builds the lines of the menu of the windows again.
- **The pointer lock ends at a switch**, as at each change of the focus ([doom.md](doom.md)).
- **The workspace entries of the menu of a title bar show no keys.** The compact menu has the room of "Snap right" and its keys; a label with Control+Alt+Shift+2 does not fit.

## State

Built: the workspace of each window, the switch, the move by keys and by the menu of a title bar, Alt+Space, the filters of each reader, the machine steps. Left: a sign of the shown workspace on the bar itself.

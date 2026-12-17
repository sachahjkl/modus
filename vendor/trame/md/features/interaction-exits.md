# Interaction exits

A tree drag borrows the viewport only while the pointer is inside. Apply edge velocity directly.
An eased target keeps moving after the pointer stops. A wake requests another build, never an expansion.
Only a fresh hit in the same drag generation can finish the dwell. Keep the IDs opened by this drag.
Explicit opens take ownership. Release the rest on exit, after resolving the destination against the rows on screen.
If the cursor disappears with a temporary branch, move it to the outermost closing ancestor.
Its old index can name an unrelated sibling. Keep other selected records by ID.

Reject clipboard text before the first history checkpoint. Return the reason to the field and announce it locally.
Rolling back an edit loses redo state. A deletion instead needs the old index and the new count.
The successor takes that index. The last deletion needs an explicit action because an empty list has no row.

The shortcuts sheet reads reasons for visible commands from the same state callback as the menu.
Borrow the command set, not its first table. Resolve the table and version together once per build.
The caller can release a replaced table before the next build. The mask and extra lines belong to the sheet's caller.
Cache the key list, never the selection. Keep the existing record anchor and trash serial:
a change of selection neither moves the reading position nor changes the edit a notification can undo.

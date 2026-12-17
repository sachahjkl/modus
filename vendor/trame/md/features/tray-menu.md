# Linux tray menu

The panel can ask for item properties before it reads the layout. It can also ask for a subtree, then use its IDs
in a later property request or click. Reading a layout cannot allocate or renumber IDs.

The tray indexes its copied menu when the menu changes, before it announces the new revision. The index follows
tree order. ID `0` is the synthetic root. `GetLayout`, `GetGroupProperties` and `Event` share this index.
The index borrows entries from the tray's copy and lives on the same thread.

Both reads use the same property writer. An empty name list selects all non-default properties. Unknown names
are ignored. The group read includes items with no matching properties and skips unknown IDs. An empty ID list
selects the root and all descendants. The layout read uses the requested parent and depth.
The reads use only in-memory data and the existing session-bus reply path.

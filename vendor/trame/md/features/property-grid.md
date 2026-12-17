# Property grid

A row edits one named Designer field across a selection. The field name and stable object IDs identify the draft.
Section titles, translated labels and display order never identify data. A mixed value is absent, not a sentinel string.

A preview overlays the model. Writing on each keystroke leaks invalid numbers into settings and starts Designer auto-save.
Escape drops the overlay. A commit transfers one owned record to the caller. The record stores each original value,
including copies of strings, but no session pointers. The caller owns history. Before apply, undo or redo, resolve
all IDs and check the expected values. If an object closed or changed, refuse the whole operation.

Use Designer's field descriptors, labels and scalar accessors. As in the node inspector, choose the editor by type.
Numeric drafts need a line editor: a clamping drag control loses incomplete input. Keep selection summaries outside
the frame loop. Only a change to the selection or its values requires a new summary.

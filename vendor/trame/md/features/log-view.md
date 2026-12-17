# Reading a live log

The stream example dropped old lines by moving an array on the interface thread. The docking console had no data.
Both need ordered records, but only the producer knows whether a source is a channel or a compiler.
Keep the file writer in log independent. Give the view immutable records and return actions to their owner.

Reuse the indexed tree's fixed-height path in vlist. A worker builds the filtered sequence and position map together.
Bound the input before filtering. A sparse sequence is still ordered. Never use a display offset as a record identity.
Publish only the requested filter generation and increasing revisions. Keep the last accepted snapshot until its replacement arrives.

A contiguous range has two endpoints. Use single-cursor list navigation and extend the range with Shift.
Avoid an explicit set: selecting all must cost the same as selecting one row.
Intersect the range with surviving records before resolving the cursor. Preserve the first visible sequence across eviction.
Keep producer sequences increasing. The worker orders the snapshot, including its copy buffer, for display.
This keeps range selection, eviction and copying in screen order without reversing a batch in a frame.
Reading pauses following, even when a short result fits. The follow edge is explicit: Home at the head, End at the tail.
Keep selection and pointer handling in the view. A caller can draw cells inside a visible row and open a menu
by sequence. A display index can point to a different record even before the menu opens.
Severity is text because colour alone loses information in high contrast.

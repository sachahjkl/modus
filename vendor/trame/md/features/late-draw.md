# Late custom drawing

A result can arrive while the rest of the tree draws. Read it once at the last point where it can change this
recording, without waiting. A final overlay covers later siblings and menus. A general callback after building
runs too early and has no paint state.

Reserve a batch boundary at the box. Keep the effective drawing state, not pointers into stacks that can grow.
Append the late primitives to the same recording. Merge only the batch ranges into paint order. Each batch
addresses its own instances, so glyph runs and retained storage keep their indices. A damage cut names a batch
and a position inside it. Only that batch uses the position. Move its batch index with the merge.

Close a picture's own requests before sealing it: replay must never call back into a previous frame.
A frame closes before automatic damage and upload. Host's base and native overlay each close independently.
Without requests there is no split, capture or merge.

## A ready reply behind an obsolete one

The recording boundary gives the caller more time to receive a result. It cannot guarantee that the first
queued reply belongs to the current revision. In Plume, revision 1 occupied the only dequeue slot while
revision 2 had already waited over a millisecond. The application now examines at most eight replies and
stops at the first valid one. A valid reply for another document also ends the pass. Ordinary delivery
must remain scheduled after the budget runs out. The toolkit has no knowledge of the queue or revisions.

To compare the two callbacks, alternate ordinary, late, late, ordinary in the same optimized executable.
Replay the same twelve revisions in each block. Check the actual Vulkan driver. Record enqueue, publication,
first queue read and the first frame with the matching result. Decoding can finish before publication.
Keep the deterministic test that publishes during status drawing: a timing sample cannot replace it.
An offscreen result says which frame contains the change, not when a monitor displays it.

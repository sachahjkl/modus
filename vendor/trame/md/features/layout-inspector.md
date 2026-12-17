# Explain a widget's size

A narrow label can be a short request or a large request constrained by an ancestor.
The final rectangle alone cannot distinguish the two. Keep the requested size at the end of the
downward pass, before the parent distributes a deficit. Keep the last pass if scrollbars change the space.
For a floating percentage, the parent resolves the request after its own children have a size.

Look up a live widget by its existing key. Report its path toward the root, never scan unrelated subtrees.
Report the measured difference, not a guessed cause. Wrapping, percentage recalculation and shrinkage can
all change a size. Keep percentages dimensionless and use the same CSS pixels as the tree for lengths.

The source location comes from the same frame as the key. It is available for named boxes when warnings
are enabled. Reuse the DOM's colour conversion so both inspectors show the same style.

Name the parent that resolved a smaller size on each axis. A parent can itself have lost room.
Following those edges distinguishes the immediate constraint from an earlier reduction.

## Findings

Ask for evidence on one live key after layout. Both tests and the inspector read the same report.
One evaluation per rule on that key gives one finding even when several samples fail.
The path uses keys rather than labels. A selection carries the build and rule as well as the key.
Reject a stale selection instead of explaining a later layout. Keep the report in temporary memory.

Geometry cannot establish intent. A box can declare a fit contract, a target minimum, an independent
action, an equivalent command and the final colours at the text. An unknown backdrop has no ratio.
Use actual hit winners without registering input owners. Test the Tab order rather than the focus flag.
Keep exceptions on the box for this build only. A reason and an exact rule are mandatory.
Keep both duplicate callers on the original box even when the persistent warning already exists.

## Frozen layout

Keep one explicit capture per DevTools server. Own the encoded result so frame strings, boxes and
accessibility nodes can expire together. Reserve the selected path first. Spend the remaining budget
on children, starting at the selection. Use local indices because anonymous boxes share key zero.
Reject a path that cannot fit. A failed refresh must leave the previous capture available.

Run findings only for the selection. A rule link must match its key and build before capture.
Navigation reads only stored bytes. Keep missing measurements null rather than borrowing a later
accessibility tree or attributing a frame's cost to one widget.

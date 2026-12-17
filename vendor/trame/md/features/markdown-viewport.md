# Long Markdown previews

Technical blocks share square corners across themes. The table frame defines both the visible edge
and the clip. A program's frame callback can set the radius explicitly. The row group, scroll box
and rows stay square so the painter does not add a second curve inside a custom frame.
Keep vertical padding inside the cells so the first and last backgrounds meet the frame.
Apply the optional header fill to the first row inside the scroll box, behind its cells.
Use the shared header-band painter for that background alone. Machined shades the band.
Flat uses the fill color directly. Keep the table frame's clip and let it define the corners.
Zero alpha leaves the frame visible through the header. The rule and body stripes keep their own colors.
With table fill enabled, use the inner width from the previous layout, inside any frame border.
Round the cumulative shares so columns meet the inner edge without drift. Keep natural width
measurements separate so a narrow frame uses the same horizontal scroll as an unfilled table.

Plume owns the scroll box and synchronises it with the editor. A nested virtual list takes the wheel,
focus and selection from the document. Use only its height index. Prepare the index and list metadata
on the parsing worker. The UI owns the resulting document after transfer.

Use the original block number for keys and the original fence ordinal for diagrams. Keep one renderer.
A list can start above the viewport. Cache the number of digits per indentation level across its whole run.
Reserve the widest digit at display size. Changing the zoom must not measure every list item again.

Keep heights in text-size units. After a resize, old measurements are estimates until those rows appear.
Measure the previous visible wrappers before finding the next range. Correct both offset and target for
changes above the first visible block. Respect a held scrollbar and an explicit jump to the end.
An unmeasured document needs only an estimated extent, not a hidden first layout of every paragraph.

Declare selection rows on the document's parent. Retain at most the two selected endpoints outside the
normal range. Copy reads intervening text on demand, without building boxes or exposing Markdown syntax.

An inline image contributes one link run in both preview modes. Use the alt text or a file name as its label.
Keep the original target for activation and the context menu. Store the image metadata next to the cached runs.
If the program supplies a visual, build it just before the caption, in source order.
The visual does not contribute copy or search text. The caption and its neighbours form one logical text.
Link the existing text boxes at build time. Join their frame-owned text only when find visits the paragraph.
Use the block index and the occurrence within the block for identity, independent of the target and viewport range.
The viewport measures the visual with its block. A callback can run in overscan or for a retained selection endpoint.
It can also stop running while its block is outside those ranges. The program owns loading and texture lifetime.

## Centred reading column

Tower and Plume keep widths in logical pixels before document zoom. Their scroll boxes stay full width.
Place two splitters over the gutters, outside the scrolling content. Each moves half the width change.
Use the existing splitter for capture, keyboard and accessibility. A narrow window clamps only the layout.
Do not persist the clamp. Save the preference on release or a completed keyboard action.
In a split narrower than the preference, start an inward drag at the visible width. Hide the handles
only when there is no grip space or the column cannot shrink to a legal width.
The grips are the only visible resize affordance. A border colour disappeared on Plume's light canvas.
Use opaque ink at 3:1 contrast or better. Align both edges to physical pixels to avoid two half-covered columns.

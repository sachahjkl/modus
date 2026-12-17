# Review a patch

Tower's `src/diff_full.fm` already passes a document and a layout preference to Trame.
Keep its clipped, selectable rich text, gutters and virtual rows. A configuration comparison also needs
source navigation, but has no staging operation. Keep staging opt-in and leave both effects to the caller.

A display row cannot identify a change. Two deleted lines opposite one added line occupy three stacked
rows and two split rows. Index each parsed line by split row and hunk when the worker prepares the document.
Keep the selected line and its side separate from the top line and its fractional offset. Map both through
the index on layout changes. Padding has no identity. A missing newline belongs to the preceding line.

A hunk ordinal only means something within a snapshot. Bind each request to the two revisions that produced
the patch. Recheck both at dispatch, even if a refresh produced identical text. A new snapshot resets navigation.

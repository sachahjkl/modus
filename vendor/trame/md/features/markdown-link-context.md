# Markdown link context

The program supplies the actions for a link. Markdown supplies the target from the rich paragraph's pointer hit.
Reuse that hit for headings, prose, lists and table cells in both the full view and the viewport.
Each visible fragment of a wrapped link has the same target. Space outside those fragments belongs to the parent.

Claim the right press through `ui.context_take` only when the pointer hits a link and the program supplied a callback.
This gives the link priority over its parent and respects other surfaces drawn over the text.
Keep this path separate from activation. Keyboard navigation, selection and middle-button handling stay with the
rich paragraph.

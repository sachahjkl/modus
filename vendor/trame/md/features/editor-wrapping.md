# Editor wrapping

The multiline editor keeps the visual lines of its last text, with the text bytes that produced them.
Pointer input needs these lines before an edit. Keyboard navigation and drawing need the lines of the current text.
Use the same cache at each point, so moving a caret or building an unchanged editor does not wrap it again.

A hard newline separates paragraphs that wrap independently. Reuse complete paragraphs in the common prefix and suffix.
Wrap the changed paragraphs from their start with the regular line breaker.
A soft wrap is not a safe boundary: a change can move the following break or change the shaping of the line.
Shift the suffix line offsets and paragraph numbers when the middle changes length.

Visit the backend's break opportunities in order. Treat the paragraph end as an opportunity even when the backend omits it.
Measure candidates from the current line start. Stop at the first one that exceeds the width, with trailing spaces excluded.
Measuring the whole remaining paragraph on each line repeats work proportional to the length of the suffix.

If the first opportunity is too far, make progress at grapheme boundaries. Continue that split across lines without
measuring the rest of the unbreakable span again. When a grapheme scan reaches the opportunity's trailing spaces
or its end, check the trimmed width and resume the regular search if it fits.
Keep hanging spaces in the line's byte range for drawing, hit testing and caret movement.

The buffer is public and some clients write to it directly. Compare exact bytes instead of relying on an edit notification.
This also covers committed IME text, paste, undo and accessibility edits.
Discard the layout when the effective wrap width, font state, font generation, face or size changes.
Keep the frame's draw data separate: an edit after the widget builds must not change that frame.

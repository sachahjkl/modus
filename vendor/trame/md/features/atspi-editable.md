# AT-SPI EditableText

A range edit is one request. A separate selection change can race with input or another reader.
Use the same run IDs and grapheme indices as Text so grafts can translate both ends.
Only the insertion length counts UTF-8 bytes. Positions count Unicode scalars.

The worker owns the inserted string until delivery. It drops edits when the published value changes.
The widget checks the last published value against its buffer before any clipboard or history change.
A paste keeps the requested byte position and original text until the clipboard answers.
Moving the caret cannot redirect it. A changed buffer invalidates it.
Copy leaves the selection alone. Cut requires a clipboard writer before it deletes text.

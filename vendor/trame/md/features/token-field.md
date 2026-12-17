# Token field

A tag list and a recipient list share editing rules. They disagree on valid text and own their lists.
The field reports each candidate and its rejection reason. The caller applies accepted values and owns undo.

The draft belongs to line_edit. A clipboard batch is independent of the draft. Queue it during IME preedit:
joining it to the caret can turn an unfinished address into a different valid address.
Only committed text belongs to the draft. A frame that ends composition cannot also submit it.

Two distinct Backspace presses protect the last value. Remember its stable ID, not its index.
Show a bounded tail. The application owns the full list and can use a separate list view for large sets.

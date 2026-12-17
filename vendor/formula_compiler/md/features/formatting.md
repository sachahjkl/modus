# Visual groups in source

Align the equals sign of adjacent assignments at the same indentation.
Include declarations, compound assignments and record initializers. A blank
line, standalone comment or unrelated statement ends a group. Do not treat
comparisons, named arguments or operators inside literals as assignments.

Align field types in a struct. Split a group if alignment adds more than
eight spaces. Keep the author's line breaks and argument groups in calls.

Separate a type name from its opening brace in declarations and literals.
Separate a procedure body from the no-return marker `!` as well.
Keep punctuation forms such as `.{...}` intact.

Separate procedures and the statements around a loop with a blank line.
Keep comments and attributes with their subject. Do not pad block edges.
An array comprehension is an expression, not a loop statement.

Formatting must preserve tokens, comments and literal contents. A second
pass must produce identical bytes. Bulk formatting excludes generated and
vendored files and must not rewrite unrelated work.

Share the source tokens between spacing and statement grouping. Reuse
positions from rendering to align fields and assignments. Verify changed
output independently. Identical bytes need no second lexical check.

Parallelize across files. Each worker owns its scratch memory. Bound the
number of outstanding results and publish them in traversal order. Keep
one file on the calling thread. Never race writes to repeated paths.

A standalone line comment `// fmt:skip` protects the next physical line.
`// fmt:off` and `// fmt:on` delimit a protected region. Preserve the
protected bytes including whitespace and original line endings, even
inside a call. Continue tracking the surrounding syntax across the region.
Ignore lookalikes in raw strings, quoted strings, and block comments.
Reject unmatched markers without writing the file. Keep the common
case without directives on the normal formatting path.

## EditorConfig

Keep the parser and section matcher in `std:devenv/editorconfig`. Both work on
memory so editors can inspect unsaved files. Only the resolver reads the disk.
Use `std:text/glob` for path patterns and the standard path operations.
Keep Formula defaults and diagnostic IDs out of the library.

Resolve standard EditorConfig properties for each source path before dispatch.
Read each directory once per run. Pass values to workers, not mutable configuration.
All modes use the same settings. A nearer file or later matching section overrides
individual properties. Stop at `root = true`. An unset property uses the formatter default.

Keep tabs, LF, trimmed line ends and a final newline by default. Use spaces
for alignment after indentation. A tab advances to the next tab stop.
Keep manual call breaks. Do not wrap lines to a configured width.
Protected lines and literal contents take precedence over whitespace settings.
Use the native bootstrap toolchain without a system EditorConfig library.

Consumers pin the formatter independently from their compiler. The
composite action builds its own revision from the bootstrap sources.
This keeps style checks consistent across projects with different language
versions. Formula checks its own build and includes the first-party
`library/vendor` module explicitly.

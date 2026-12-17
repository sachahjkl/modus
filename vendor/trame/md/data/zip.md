# ZIP entries

## Integrity checks

The central directory supplies each file's expected CRC-32 and lengths. With a data descriptor,
the local header can contain zeroes. A successful read must return exactly the declared bytes
and match their CRC, even for an empty file. Never return partial output after a mismatch.

Browsing can omit unsafe names and show the last entry for a path. An integrity check cannot
report success after silently omitting an entry. Strict indexing checks names before normalization
and accounts for all central records. Keep metadata checks separate from reading file contents
so the caller can report progress and cancel between files.

Reject duplicate paths, including a file and directory with the same name. Compare each local
name with its central name and bound the data before the central directory. Explicit directories
need validation during indexing because callers skip them when reading the files. A deflated
empty directory has a nonempty compressed stream. A parent implied by a child needs no record,
but a file cannot occupy that parent path, regardless of record order.

## Empty directories

Paths imply parent directories only when a file exists below them. An empty directory needs its own entry.
Keep the caller's choice explicit: an empty file and a directory both have zero bytes.
Use a trailing slash in both headers and set both Unix and DOS directory attributes.
Readers that use only one of these signals must agree.

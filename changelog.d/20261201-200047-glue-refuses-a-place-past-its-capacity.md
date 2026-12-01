type: Fixed

**A place past its capacity is refused by each C export.** The pinned lexpkgs refuses, in its glue, a table or bytes whose count is above its capacity, so SQLite, Lua, zstd and the test programs of the thin libc check it at one place.

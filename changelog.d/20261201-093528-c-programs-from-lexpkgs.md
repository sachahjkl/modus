type: Changed

**Typed exports for the C programs.** SQLite, Lua and zstd now come from the C packages of lexpkgs, which pins.lex pins: modus holds no copy of their glue, and their exports take typed bytes, records and texts and give the call outcome with an error record, so a size is never read as an error. The exports are named after their package (`sqlite_session_execute`, `lua_run`, `zstd_compress`), `lua_run` gives the status of a script in a summary row, and an output that does not fit is refused whole with `Too_Small`.

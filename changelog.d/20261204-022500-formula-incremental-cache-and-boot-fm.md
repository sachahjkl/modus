type: Changed

**Incremental BLAKE3 caching for Formula modules and seven more native Formula modules.** `modustool build` and `modustool_fm` now store a content-hashed `.formula_build_stamp` for each Formula module and skip recompiling unchanged modules when inputs and outputs match, while `--clean` or any source, library, define, or flag change invalidates the stamp immediately. Seven more modules (`bootstrap_chain`, `clock`, `locks`, `pages`, `processors`, `scheduler`, and `tables`) now live as native `.fm` sources with pure-Formula layout tests.

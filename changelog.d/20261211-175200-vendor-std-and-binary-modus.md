type: Changed

**Vendored Formula standard library and freestanding module writer**: the repository now carries the pinned Formula standard library under `vendor/std` verified against `lexicon.lex` and `pins.lex`, and writes module binaries through freestanding `std:binary/modus` instead of `modus:contract/module_file_writer`.

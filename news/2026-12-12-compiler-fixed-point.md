title: The rebuilt Formula compiler reproduces itself on modus
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The comparison process built the callable Formula driver and compared its 4,018,176 bytes with the Linux debug build. It loaded that module and ran its compile_module export. The second generation matched the first byte for byte and by BLAKE3.

The Lex recipe engine built the second generation on a cache miss. After the process cleared the index, the engine recovered the same module from its private store. A request for the other build mode missed the cache.

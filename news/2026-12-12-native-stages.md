title: The native bootstrap reaches M0
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The 619-byte seed reproduced itself on modus. The next two stages also reproduced themselves. M0 expanded the source of cc_amd64 to 59,252 bytes. The linker produced 17,309 bytes with the same BLAKE3 hash as the host reference. Six cache requests returned the original outputs.

title: The native bridge compiles the seed sources
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The native linker produced a 116,457-byte bridge module. It compiled twelve seed files on modus without a Linux guest. All 1,657,463 bytes of the resulting hex2 text gave the same BLAKE3 hash as the host reference. The test stops before running seed.

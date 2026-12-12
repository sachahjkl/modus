title: modus rebuilds the Formula driver
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The native comparison process built the Formula driver for modus in 0.73 seconds including verification. All 6,377,994 bytes matched the debug module built on Linux. A clean run with two workers took 19.90 seconds including the console volume.

The compiler sources and the standard library are now separate inputs of each Lex module recipe.

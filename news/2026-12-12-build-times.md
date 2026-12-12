title: The console rebuild skips blocks of zeros
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

Two clean debug runs with two workers took 91.62 seconds before the change and 17.95 seconds after it. The native build and comparison of storage went from 36.22 seconds to 0.88 seconds. The console volume still matched Linux byte for byte.

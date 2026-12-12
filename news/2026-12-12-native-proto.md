title: The native seed chain runs proto
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

M0 and hex2 built a 9,146-byte proto module on modus. It compiled the bridge sources without a Linux guest. The BLAKE3 hash of all 366,325 output bytes matched the host reference. The test stopped before running bridge.

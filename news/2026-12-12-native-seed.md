title: The native seed compiles bootstrap
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

Bridge and hex2 built a 773,983-byte seed module on modus. It compiled bootstrap without a Linux guest. The BLAKE3 hash of the 6,074,368-byte output matched the host reference. The test stops before running bootstrap.

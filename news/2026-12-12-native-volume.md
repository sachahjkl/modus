title: A second machine boots the volume written by modus
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The first machine wrote a 64 MiB disk through the block service. All 67,108,864 bytes matched the Linux reference. A second machine booted that disk, reached the console with 27 modules and shut down cleanly.

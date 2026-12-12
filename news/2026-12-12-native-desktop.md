title: The desktop boots from a build that starts at hex0
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The native Formula driver rebuilt 51 desktop modules, the kernel, the signed image and the EFI program. All 69,181,440 bytes of the FAT32 volume matched the host reference. A new machine booted that disk, opened Clock, Notes and Files and shut down cleanly.

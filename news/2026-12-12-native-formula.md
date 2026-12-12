title: Formula builds the console modules on modus
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/TOOLS.md

Formula ran on modus without a Linux guest. In a debug build, all 27 console modules and the kernel object matched the Linux build byte for byte. The BLAKE3 hashes matched too.

Run `modustool machine formula --debug` to repeat the comparison. Linux still assembles the processor and memory routines, links the kernel and builds the boot image.

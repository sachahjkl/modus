title: modus rebuilds its kernel and EFI program
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

Formula assembled the processor routines and linked the kernel on modus. The kernel, all 27 console modules, the signed console image, the EFI program and the 64 MiB FAT32 volume matched the Linux debug build byte for byte.

The machine checked the test signature against its own system description. It received the public key and signature. The signing key stayed on the host.

title: Check an installation disk before writing
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The new `machine target` test starts two virtual machines. The first disk has the wrong identifier and stays unchanged. On the second disk, the guest writes across a block boundary. It flushes and reads the data back. The host checks both neighboring sectors and the rest of the disk.

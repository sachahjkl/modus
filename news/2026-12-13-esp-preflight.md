title: Check space before replacing a disk image
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The installer checks the EFI partition before opening the output file for replacement. It counts the EFI program, all three boot images, the slot selector and the FAT32 tables.

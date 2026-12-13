title: Boot the desktop from its installed disk
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/INSTALL.md

The desktop installer writes a GPT, an EFI partition and the boot files to a granted virtual disk. It reads them back before reporting success. The machine test checks both boot slots independently. The first boot writes an object to the new store. The second boot reads it from the same disk.

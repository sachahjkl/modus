title: More space for the desktop compiler
date: 2026-12-12
release: next
picture: none
kind: Fixed
guide: docs/ARCHITECTURE.md

The desktop image grew past 128 MiB. Its compiler requested more than 1 GiB in one memory object. The kernel now uses all four frame slots to address up to 4 GiB.

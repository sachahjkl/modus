title: Compile a C library in two fresh machines
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

Two machines compile stb_dxt from the pinned header and the lexpkgs adapter. Each machine tests short buffers, partial inputs and the pixels of complete BC4 and BC5 blocks. The host compares the modules from the two stores.

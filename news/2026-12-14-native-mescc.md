title: mescc compiles C on modus
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The native stage test loads the Scheme modules of mescc and nyacc from a read-only archive. It checks the complete assembly of a C function against an independent AMD64 reference.
The test also compiles TinyCC's AMD64 generator and verifies all 247,694 bytes of its assembly.

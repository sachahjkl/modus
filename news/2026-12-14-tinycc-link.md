title: Compare C programs built by TinyCC and mescc
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The stage test now links the ten TinyCC units and the Mes library. It runs the code from both compilers and compares all eight bytes of the return value. The first test uses an integer function with no external references.

title: Build all nine C libraries from source in modus
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

Two fresh machines now compile and test each C library in lexpkgs. The tests run a SQLite query, evaluate Lua, compress and decompress data, read font metrics, decode audio and mix stereo samples. The host compares each pair of modules byte for byte.

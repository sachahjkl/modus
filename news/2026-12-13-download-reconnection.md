title: Check a download across a link interruption
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The machine test disconnects the adapter after the first piece reaches storage. After reconnection, it reads the file again and checks its size and BLAKE3 hash.

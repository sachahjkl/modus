title: Build the Mozilla trust store in modus
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The guest downloads the pinned Mozilla certificate data over HTTPS. A builder without network access converts it into a trust store. The machine test compares the output tree with the reference tree.

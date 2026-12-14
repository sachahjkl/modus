title: Decode images with two native C modules
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

Each machine builds the image writer and decoder from pinned sources. The decoder reads the PNG, BMP and TGA files that the writer produces. The test checks the pixels, rejects a damaged PNG and verifies that a short output buffer stays unchanged.

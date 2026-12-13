title: Download a file without unpacking it
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

Give `recipes.fetch_file` the address and the BLAKE3 hash. The service checks the bytes, keeps them as one file named `source` and verifies the stored copy on later calls.

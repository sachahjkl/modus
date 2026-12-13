title: Check issuer restrictions on HTTPS certificate paths
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The TLS client now checks signing rights and path length up to the trust root. Offline tests verify five source hosts against the pinned Mozilla roots.

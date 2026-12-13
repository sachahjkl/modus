title: Check HTTPS source requests before sending them
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The HTTP client checks each redirect against the granted hosts. A test sends a request through a TLS 1.3 session in memory and checks the decrypted bytes.

title: Fetch the GitHub icon from modus
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The guest resolves github.com, verifies the certificate and reads the icon over HTTP/1.1 and TLS 1.3. The test process has a network grant for github.com on port 443 only.

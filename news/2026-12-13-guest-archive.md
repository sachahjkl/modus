title: Verify an archive over HTTPS in the guest
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The guest reads a gzip archive from a local HTTPS server. The first HTTP chunk ends inside the gzip header. After authenticated shutdown, the guest checks the file and reports both hashes.

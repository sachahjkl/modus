title: Connect to the native SSH server with OpenSSH
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The guest listens on TCP port 22 in the SSH test image. OpenSSH checks the guest host key, tests an unlisted client key and runs the status command with the authorized key.

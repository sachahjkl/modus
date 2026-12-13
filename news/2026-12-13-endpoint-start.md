title: Wait for the network service before running a named client
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

The root service creates the process and waits for the network service to accept its TCP name grant. Other programs can still start during this wait.

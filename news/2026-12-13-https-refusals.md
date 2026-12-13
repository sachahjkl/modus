title: Check HTTPS refusals in four isolated boots
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/NETWORK.md

Run `modustool machine https_refusals` to check three certificate refusals and a TCP close after the full response without a TLS close notification. The guest must report the expected reason and publish no archive.

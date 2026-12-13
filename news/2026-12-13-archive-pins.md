title: Identify both the archive and its tree
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/LEX.md

An archive pin records the HTTPS address and two BLAKE3 hashes. One identifies the downloaded bytes. The other identifies the unpacked tree. Lex checks the declaration against the pin without a network request.

title: Lex builds drawing in isolation
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

The drawing module built on modus with its compiler definition matched the host module byte for byte. A separate test added a child to math. The child changed the recipe without adding an import.

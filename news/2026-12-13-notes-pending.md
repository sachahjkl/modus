title: Keep the last edit when the store is busy
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/DESIGN.md

When the previous write still owns the save buffer, Notes keeps the edited note open. Its next save includes the latest text.

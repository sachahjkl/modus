title: Check replacement pins before a download
date: 2026-12-13
release: next
picture: none
kind: Fixed
guide: docs/LEX.md

If you remove a source override or change its path, the old pin can no longer authorize an update. Run `modustool pins check` to find the mismatch. A refused update leaves the saved pins intact.

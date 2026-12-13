title: The assistant on the desktop
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/CONSOLE.md

Run `start("assistant")` in the desktop console. The window fits its tile and keeps requests in its private store before a runner connects.

The window test reopens the assistant twice. It checks that the second request follows the first and that both survive the next start.

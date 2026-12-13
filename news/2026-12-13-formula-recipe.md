title: Build a Formula recipe from a lexicon
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/LEX.md

A lexicon can now give its own source tree to `modus.catalog.formula.module`. Editing the source changes the recipe hash. The compiler and standard library still come from the pinned catalog.

The development desktop runs two versions of a process from the same disk name. The second version prints a different message. Neither build needs a network adapter.

title: Pin a replacement source in the parent lexicon
date: 2026-12-13
release: next
picture: none
kind: Added
guide: docs/LEX.md

Two inputs can now share a sub-lexicon and select different versions of its dependencies. Put the pin for each replacement under the corresponding input in the parent's `pins.lex`. A missing replacement pin stops evaluation instead of selecting the original source.

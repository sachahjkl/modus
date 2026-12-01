title: Every binary format names its version
date: 2026-12-01
release: next
picture: none
kind: Decided
guide: docs/STORAGE.md

Each binary format of modus that crosses time or machines starts with the same 12 bytes: a magic of 8 bytes that no other format has, then its version. A module file, the data disk, an object of a store, a frame between two machines and each stream of `remote` carry it. One table holds the 72 formats.

A reader refuses another magic or another version with a sentence that names both values: "The module file is not read: its version is 3, and this system reads version 9 only". A machine or a viewer of another build is refused by its version, never read as damaged bytes.

There is no migration before 1.0: a new version of a format refuses the old one.

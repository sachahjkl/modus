title: Sign C library builds from source
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

Recipes gives each C builder read-only access to the pinned compiler and source files. The builder writes the module to an empty store. The guest tests the module and reads the result again from the cache. The publisher checks every recipe and output tree before signing.

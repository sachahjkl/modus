title: modus builds agenda from its Lex recipe
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

On a fresh disk, the service refused to build agenda until calendar had a realisation. The isolated builder then generated the program on modus and used the module from that realisation. All 8,195 bytes of agenda matched the host reference. A second request returned the same output tree from the cache.

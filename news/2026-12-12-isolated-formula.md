title: An isolated Formula process builds math on a cache miss
date: 2026-12-12
release: next
picture: none
kind: Measured
guide: docs/REPRODUCIBLE_BUILD.md

On a fresh disk, the recipe service started Formula with a read-only source tree and an empty output store. The 12,593 bytes of the debug build of math matched the host module. The debug object named that module by hash. A cache-only request returned the same output tree.

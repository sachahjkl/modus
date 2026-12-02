type: Added

**Realisation-based bootstrap chain check.** `plans_recipes.bootstrap_chain_check` reads each native bootstrap stage's realisation and stored output bytes, verifies their BLAKE3 digests and fixed points, and fails naming the stage and exact first differing byte on any missing realisation or one-byte change, verified in host tests and live in the `bootstrap_chain` machine test.

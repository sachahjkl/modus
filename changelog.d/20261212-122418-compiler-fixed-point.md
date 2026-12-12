type: Added

**Formula fixed point on modus.** `modustool machine formula` now runs the rebuilt compiler and checks that it reproduces itself. The test verifies a local recipe build on a cache miss and reads the result again without a builder.

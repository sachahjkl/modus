type: Fixed

**A verify build that refuses with nothing to compare.** `recipes.build` in the mode `Verify` is refused with `Nothing_To_Compare` when no cache gives a signed realisation of the recipe, and the builder does not run. Before, it built the recipe locally and reported a success that compared nothing.

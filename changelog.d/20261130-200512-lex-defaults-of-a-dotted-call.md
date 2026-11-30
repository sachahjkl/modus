type: Fixed

**Defaults in a dotted call of a bound declaration.** A call such as `catalog.github.source(repository = "a/b")` now gives each omitted parameter its default, as a call of a function of the declaration itself does, in place of an absent value.

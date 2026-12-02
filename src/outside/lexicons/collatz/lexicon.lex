// collatz as a lexicon (src/md/features/application_lexicons.md): its source
// is the tree of this folder, and its module is the C module of collatz.c,
// built by the C builder of the catalog of the release of modus that its
// input pins.
lexicon {
  about    = "Computes the Collatz stopping time for positive integers.",
  license  = "MIT",
  keywords = ["collatz", "math"],
  source   = here(),
  inputs   = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs  = {
    default = described(modus.catalog.c.module(here(), "collatz.c"), {
      about    = "Computes the Collatz sequence length for a given number.",
      category = .Library,
      keywords = ["collatz", "sequence"],
    }),
  },
}

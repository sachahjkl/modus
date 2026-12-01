// collatz as a lexicon (src/md/features/application_lexicons.md): its source
// is the tree of this folder, and its module is the C module of collatz.c,
// built by the C builder of the catalog of the release of modus that its
// input pins.
lexicon {
  source = here(),
  inputs = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs = {
    default = modus.catalog.c.module(here(), "collatz.c"),
  },
}

// collatz as a lexicon (src/md/features/application_lexicons.md): its source
// is the tree of this folder, and its module is the C module of collatz.c,
// built by the C builder of the catalog of the system.
lexicon {
  source = here(),
  outputs = {
    default = catalog.c.module("collatz.c"),
  },
}

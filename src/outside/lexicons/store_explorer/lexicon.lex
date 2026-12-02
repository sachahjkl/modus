// store_explorer as a Lex lexicon (src/md/features/store_explorer.md): an
// outside module whose source is this folder tree, built by the host builder
// and distributed through the signed object cache.
lexicon {
  source = here(),
  inputs = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs = {
    default = recipe(modus.catalog.modules.host.module, {
      source = here(),
      target = "store_explorer",
    }),
  },
}

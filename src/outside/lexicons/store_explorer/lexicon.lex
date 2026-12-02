// store_explorer as a Lex lexicon (src/md/features/store_explorer.md): an
// outside module whose source is this folder tree, built by the host builder
// and distributed through the signed object cache.
lexicon {
  about    = "Inspects versioned object stores, generations, and stored records.",
  license  = "MIT",
  subjects = .Storage | .Graphics,
  keywords = ["store", "explorer", "inspector"],
  source   = here(),
  inputs   = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs  = {
    default = described(recipe(modus.catalog.modules.host.module, {
      source = here(),
      target = "store_explorer",
    }), {
      about    = "Displays store objects, versions, and byte contents interactively.",
      category = .Application,
      subjects = .Storage | .Graphics,
      keywords = ["store", "explorer"],
    }),
  },
}

// db_browser: sandboxed SQLite GUI application for modus.
// Content-addressed inputs; zero ambient disk or network access.
let
  default_build = {
    source = here(),
    target = "db_browser",
    heap = 2 MiB,
  },
  release_build = default_build with { heap = 4 MiB },
in
lexicon {
  about    = "Browses and queries relational databases in a sandboxed window.",
  license  = "MIT",
  subjects = .Storage | .Graphics,
  keywords = ["sqlite", "database", "browser"],
  source   = here(),
  inputs   = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs  = {
    default = described(recipe(modus.catalog.modules.host.module, release_build), {
      about    = "Opens and inspects relational tables and query results.",
      category = .Application,
      subjects = .Storage | .Graphics,
      keywords = ["sqlite", "database"],
    }),
  },
  development = {
    stores = [store("db_browser", .Read | .Write)],
  },
}

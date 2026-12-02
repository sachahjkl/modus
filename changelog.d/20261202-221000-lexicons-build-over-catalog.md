type: Added

**Lexicons build on a machine over the catalog of modus.** Each boot image now carries the `modus_source` resource with the reached catalog source objects and unsigned `Boot_Image` realisations of its shipped module recipes, `recipes` resolves `Boot_Image` realisations and serves local or remote tree objects via `recipes.fetch_object`, and `recipes.build_lexicon` and `lexicons.install` fetch `Tree_Absent` objects on demand so `collatz`, `db_browser`, and `store_explorer` evaluate and yield verified modules on a machine again.

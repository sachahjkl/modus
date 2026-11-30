type: Added

**Inputs declared in project.lex and pinned in pins.lex.** The external sources of the repository are declared in Lex with `catalog.github.source` (a branch, a tag, a commit, or the newest tag that matches a version pattern), and `modustool pins update` pins each one in `pins.lex` with its commit, its BLAKE3 tree hash and its Nix archive hash; `modustool pins check` refuses a `pins.lex` that is not in its one canonical form, and Nix reads that form to fetch `lexpkgs` for the build.

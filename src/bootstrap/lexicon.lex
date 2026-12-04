// The bootstrap lexicon (src/md/features/bootstrap.md): declares the
// content-addressed bootstrap stages (`hex0`, `hex1`, `hex2`, `M0`, `chibicc`,
// `formula`, `modus`) over the catalog of modus and builds the cached
// bootstrap verification module `chain_verify.c` through `modus.catalog.c`.
lexicon {
  about    = "Declares the hex0-to-modus bootstrap chain and builds its cached verification module.",
  license  = "MIT",
  keywords = ["bootstrap", "hex0", "chibicc", "formula"],
  source   = here(),
  inputs   = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
  },
  outputs  = {
    chain   = described({
      hex0 = {
        source  = "hex0/hex0.hex0",
        builder = modus.catalog.modules.hex0.module,
      },
      hex1 = {
        source   = "hex1/hex1.hex0",
        built_by = "hex0",
      },
      hex2 = {
        source   = "hex2/hex2.hex1",
        template = "hex2/module-amd64.hex2",
        built_by = "hex1",
      },
      m0 = {
        source   = "M0/M0.hex2",
        template = "hex2/module-amd64.hex2",
        built_by = "hex2",
      },
      chibicc = {
        compiler  = modus.catalog.modules.c_compiler.module,
        assembler = modus.catalog.modules.assemble.module,
        builder   = modus.catalog.modules.c_builder.module,
      },
      formula = {
        built_by = "chibicc",
      },
      modus = {
        built_by = "formula",
        host     = modus.catalog.modules.host.module,
      },
    }, {
      about    = "Describes the content-addressed bootstrap stages from hex0 through chibicc and Formula to modus.",
      category = .Library,
      keywords = ["bootstrap", "chain"],
    }),
    default = described(modus.catalog.c.module(here(), "chain_verify.c"), {
      about    = "Verifies hex0 nibble decoding and bootstrap stage count as a cached C module.",
      category = .Library,
      keywords = ["bootstrap", "hex0", "verify"],
    }),
  },
}

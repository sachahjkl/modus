# Lexicon inputs: sources named in the file, outputs as the value, and input overrides

A lexicon names where each of its inputs comes from in its own file, and pins each one in `pins.lex` beside it. The value of a lexicon is its outputs. A parent lexicon gives a sub-lexicon another value for one of its inputs with `with`, in its own two files: the value of a lexicon is a fixpoint over its own inputs, so an override changes each output that reads the input.

The terms Lexicon, Sub-lexicon, Transient catalog, Input source, Source function, Input override and Pin are in [`docs/glossary/code.md`](../../../docs/glossary/code.md), with Catalog declaration, Declaration input, Declaration reference, Output entry, Realisation, Module description, Module recipe and Toolchain seed. The declarations, `with`, the thunks and the pins are in [declarations.md](declarations.md); the sources over HTTPS are in [sources_over_https.md](sources_over_https.md); the host tier of the pins is [../infrastructure/host_pins.md](../infrastructure/host_pins.md); the operator `|` of the rights is in [flag_sets.md](flag_sets.md).

## Purpose

- **A lexicon means one thing on every machine.** A name that a machine resolves from its own state (the catalog that it runs, a table of publisher keys, a channel, a registry) gives one file two meanings on two machines. Each input of a lexicon names its place, and its key when it is signed, in the file.
- **A lexicon does not move when the system moves.** The catalog of the system is an output of the lexicon of modus, which a lexicon takes as any other input, at a pinned commit.
- **A parent decides for its sub-lexicons.** A parent gives a sub-lexicon its own modus, or a patched source of one of its inputs, in its own `lexicon.lex`, and the evaluation checks it: a wrong input name is refused.
- **Short to read.** An input from GitHub is one call; an output of an input is `lexpkgs.zstd`.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": a lexicon given by its tree hash gives one value on every machine.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "20. No ambient access: the other holes to close": a name that each machine resolves from its own table is ambient state.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "22. General mechanisms, and a plain expression for each frequent task": an override is the composition `with` that exists, and a source is one call.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "19. A command is a function: no text between processes": an override crosses a border as typed records, never as a text that a service parses.
- [declarations.md](declarations.md), "Declaration inputs and pins": `with` has one meaning, the replacement of the fields of a record, and it refuses a field that the record does not have; an evaluation reads the pins and never the network; one changed line of `pins.lex` is one input that moved.
- [declarations.md](declarations.md), "Lex v2 engine: compact AST, register bytecode VM, sorted shapes, and incremental caching": a record literal has no implicit self-binding, and `rec` and `fix` are not part of Lex.

## The decisions against the designs

These decisions change designs that existed. Each change is stated with the form that keeps the properties:

1. **No channel and no global name.** [declarations.md](declarations.md) had `follow(publisher, name)`, a table `keys` of the principal, and `catalog` as the catalog of the machine in a lexicon. Each one is a name that the machine resolves, so a lexicon was not self-contained. They are removed from a lexicon. A signed input writes its key beside it (`signed_by`), and the catalog of modus is the output `catalog` of the lexicon of modus. The release pointer stays the record that a release signs on the object cache; no form of Lex follows it ("The release pointer").
2. **The source functions are names of the evaluation.** [declarations.md](declarations.md) refused "`git(...)` as a word of Lex, or a kind of source in `lexicons.update`", and put each kind of source in a module of the catalog. A catalog is now an input, so a function of a catalog cannot declare the input that gives that catalog: `modus = github(…)` then reads `modus`. The nearest form: `github`, `git` and `archive` are names of the evaluation, as `declaration` is, and the service `lexicons` holds their resolvers. A new kind of source is a new name in a release of the system. The meaning of an input does not depend on the resolver: the pin holds the tree hash, which the fetch checks.
3. **A project is a lexicon.** The function `lexicon { … }`, the file `lexicon.lex` beside `pins.lex`, and the service `lexicons` (`lexicons.update`, `lexicons.enter`, `lexicons.new`, `lexicons.inputs`). The first layer of this design renames the names `project` and `projects` of the code.
4. **The value of a lexicon is its outputs.** `lexpkgs.zstd`, never `lexpkgs.outputs.zstd`.
5. **A self-binding of `inputs`.** A record literal has no self-binding, so a bare `modus` inside `inputs = { … }` names nothing. The nearest form: the evaluator binds the name of each input to its value ("The names of a lexicon").
6. **A re-evaluation by `with`.** `a with b` keeps each other field of `a`. The nearest form: `with` keeps its meaning, and the late binding is in the name `inputs`, which the evaluator binds to the record after its overrides ("A lexicon is a fixpoint over its inputs").
7. **The parent does not record the hashes that an override gives** in its `pins.lex`: they follow from the files. It records each resolve, the resolve of an override too ("What `pins.lex` records").
8. **The catalog is recipes, not a committed file of results.** This file had `modustool ship` build the release image and commit `catalog.lex`, the hashes of its modules, before the signed tag. That put results of a build in the source, made a release run a build, and gave the catalog a mechanism of its own beside the recipes and the caches. The nearest form: the catalog is the recipes that the lexicon of modus computes, and a release publishes their realisations ("The catalog of modus is an output of the lexicon of modus").
9. **One recipe for each module, not one recipe for the system.** This file had one system recipe, whose command was the whole build of the tool, because a recipe for each module needed the imports of each module in Lex beside the table of the tool. With it, a one-line change rebuilds and re-signs the whole system, and a consumer of one module fetches or builds the whole system. The nearest form: each module folder holds its module description, `module.lex`, which the tool and the lexicon of modus both read, and each module has its own recipe ([module_descriptions.md](module_descriptions.md)).
10. **The transient catalog leaves a lexicon with the evaluator, before the catalog of modus exists.** The layers put the refusal of `catalog` in a lexicon with layer 3, which gives `modus.catalog`. The refusal comes with layer 2, the evaluator: a lexicon of the repository that read `catalog` names the input `modus` and reads `modus.catalog`, and its evaluation stops with `Tree_Absent` at the input `modus` until layer 3 gives the lexicon of modus a tree and an output `catalog`. Until then, the lexicons of `src/outside/lexicons` give no module, and each path that evaluates them stops there.
11. **The lexicons of the repository of modus take modus from the lexicon of modus.** A lexicon in the tree of modus cannot pin that tree: its pin is a part of the tree that it names. So collatz, db_browser and store_explorer, whose pins name a release with no catalog, evaluate in the repository through the output `lexicons` of the lexicon of modus, which overrides their input `modus` with the lexicon of its own tree: `declaration(subtree(here(), "src/outside/lexicons/collatz")) with { inputs.modus = declaration(here()) }`. Their `pins.lex` stays for a consumer outside the repository, which reaches a release that has the catalog. This needs the part of layer 5 where the value of an override is a declaration value ("The override"); an input source as the value of an override, with its nested pin, stays in layer 5. Refused: an argument of the tool that replaces an input (`--override-input` of Nix). It is an override outside Lex, which the review of `lexicon.lex` does not show.
12. **The tree source holds objects, not files.** Layer 2 keyed each file of a tree by the tree hash and its path, so a tree source could give a file under a tree whose node does not name it, and `entries` and `subtree` had no node to read. The nearest form: the tree source holds the node of each tree and each file by its hash, the border checks each against its hash, and the evaluator walks a path through the nodes ("The tree source").

## The chosen form

### The transient catalog is in the console only

In mode `console`, `catalog` is a declaration reference to the catalog declaration of the release that the machine runs. A system update changes it. A plan that a principal writes at the console reads it, and the applied plan records its hash. In a declaration, `catalog` is no name: a lexicon that reads it is refused with `Unknown_Name`, and the sentence names the input of modus to write in its place.

### An input names where it comes from

An input source is one of:

| Input source | Where |
|---|---|
| `github("owner/repository", …)` | the git repository `https://github.com/owner/repository` |
| `git("https://…", …)` | a git repository on any host that serves the smart HTTP of git |
| `archive("https://…", provenance = .Source)` | an archive at an HTTPS address with explicit [provenance](lexicon_metadata.md) |
| `github_release("owner/repository", tag = …, file = …)` | a release file of GitHub |
| `declaration(blake3:…)` | one exact declaration, from any source of the substitution policy |

- **The first argument has no name**: the repository or the address. The others are named.
- **The reference.** `branch`, `tag`, `commit` or `newest_tag`, as [../infrastructure/host_pins.md](../infrastructure/host_pins.md) gives them, and at most one. With none, the input follows the default branch: the branch that `HEAD` of the host names. The pin records that branch (`branch = "main"`), so a review sees a change of the default branch as one line.
- **Why the default branch, against "exactly one reference" of the host tier.** That rule lets the reader see whether an input moves. With no reference the input moves, as with `branch`: one rule, which the glossary states. A rename of the default branch (`master` to `main`) needs no change of the file.
- **`newest_tag` never goes back.** `lexicons.update` refuses a tag whose version is lower than the version of the pin, so a host that hides the newest tag cannot move a lexicon back to an older release.
- **A signed input.** `signed_by = ed25519:<64 hexadecimal digits>` is the public key that must sign the commit or the tag: the key is in the file, beside the input. The resolver checks the signature of the git object (the SSH signature format of git, which `modustool ship` writes on each tag). The pin records the hash of the signed object (`signature = blake3:…`), and the fetch checks the signature again, so a hand edit of the pin that names an unsigned commit fails at the fetch. `ed25519:` is a literal, as `blake3:` is: a key in a text is a grammar in a text.
- **The bytes and the trust are two things.** The bytes come from any source, because a hash checks itself; the trust comes from the key that the file writes.

### The catalog of modus is an output of the lexicon of modus

`lexicon.lex` at the root of the repository of modus gives the output `catalog`. A lexicon takes it as any input:

```
modus = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:…),
```

and reads `modus.catalog.c.module(here(), "tool.c")`. Nothing in the evaluator knows the catalog.

**The rule: the repository holds the hashes of what enters the build, never of what leaves it.** The catalog is a record of recipes that the evaluation of `lexicon.lex` computes. The hash of a module is the output of a recipe, and a signed realisation states it on an object cache ([recipes.md](recipes.md), "The realisation"). A release commits nothing more than its changelog, and `modustool ship` builds nothing. The model is nixpkgs and a binary cache.

#### The lexicon of modus

```
// modus/lexicon.lex
let modules = module_recipes(here(), toolchain) in   // one recipe for each module.lex
let libc    = thin_libc_recipe(here(), toolchain) in
lexicon {
  about   = "Runs programs that call each other with typed values, each with only the handles that it was given.",
  license = "MIT",
  source  = here(),
  inputs  = {
    toolchain = github_release("sachahjkl/modus", tag = "toolchain-1",
                               file = "toolchain.tar.zst", provenance = .Native_Code),
  },
  outputs = {
    catalog = described({
      modules = modules,
      c = {
        builder   = modules.c_builder,
        compiler  = modules.c_compiler,
        assembler = modules.assemble,
        libc      = libc,
        module    = (source, path) => recipe(modules.c_builder.module, {
          assembler = modules.assemble.module,
          compiler  = modules.c_compiler.module,
          host      = modules.host.module,
          libc      = libc.libc,
          path      = path,
          source    = source,
        }),
      },
    }, { about = "The modules and the C tools of this release of modus." }),
    images = boot_image_recipes(here(), modules),
  },
}
```

- **A module of the catalog is a module recipe.** `modus.catalog.modules.console` is the recipe of the console, made from its `module.lex`, its folder, the source library, the tool, the toolchain seed and the recipes of its imports. Its output is the tree `{ module, debug }`. `module_recipes` and `boot_image_recipes` are functions of `lexicon.lex`, written in Lex over the `module.lex` files and `images.lex` ([module_descriptions.md](module_descriptions.md), "One recipe for each module"). The file `lexicon.lex` names no module and no hash of a result: the module descriptions are the list.
- **The C tools are module recipes too.** `c.module(source, path)` is a recipe whose builder is the entry `module` of the recipe of `c_builder`, and whose inputs are the module files of `c_compiler`, `assemble` and `host` and the thin libc, with the source and the path of the caller. A machine of modus runs it natively, in the time of one compile ([program_loop.md](program_loop.md)). The source is an argument because `here()` in the lexicon of modus is the tree of modus ("`here()` is the tree of its own declaration").
- **Why one recipe for each module.** The bytes of a module depend on the hashes of the modules that it imports. The imports are in `module.lex`, which the tool reads too, so the recipes and the tool share one description. A change of one module re-keys that module and its importers, and a consumer of one module fetches or builds that module and its imports.
- **Compiler inputs.** The pins `formula_compiler` and `std` select `src` and `library` from the same Formula commit. Each module recipe names both vendored trees directly. The repository root contains symbolic links outside those trees. A pin of the whole repository cannot represent them. The host compiler is still the seed until the native bootstrap produces it.
- **The host build runs the module recipes.** The flake builds the system with the store paths of the toolchain, and runs the command of each module recipe, from the same `module.lex` files. Its check `toolchain` computes the tree hash of those store paths and fails when it is not the pin of the seed. So the build that a release signs ran the inputs that the recipes name.

#### What names a recipe, and what names a result

- **A recipe hash names a computation**: the builder, the inputs and the arguments ([recipes.md](recipes.md), "The recipe"). The hash of a module recipe covers the tree hash of the toolchain seed, the tree hashes of the module folder, of the source library, of the runtime and of the tool, and the recipe hash of each import. An output entry used as an input is named by the recipe hash and the entry name, never by its output hash. So the evaluation computes each recipe hash of the catalog with no build and no cache.
- **An output hash names a result**: the tree hash of the output of a module recipe, and the BLAKE3 hash of the module file in it, the hash by which the loader finds the module.
- **A realisation joins the two**: "the module recipe R gave the tree T". It is the one record that states a result. It lives on an object cache and in the local store of a machine, never in the repository.
- **A commit of modus changes the recipes that it reaches, not always their outputs.** A change in the folder of one module changes its recipe and the recipes of its importers. A change of the source library, the runtime, the tool or the seed changes each module recipe ([module_descriptions.md](module_descriptions.md), "What a change re-keys"). A module whose bytes did not change keeps its hash, and a cache holds its object once.

#### The release publishes realisations

- **`modustool ship` does not change.** It assembles the changelog, commits, makes the signed tag and pushes. It runs no build and writes no file of hashes.
- **The job `build`** of the release workflow builds the release image as today. Beside it, as an artifact, it writes the hash of each module recipe of the release at the tag, from the evaluation of `lexicon.lex` with the tree of the tag, and the output tree of each.
- **The job `cache`** puts the module files, the output tree, the objects of the source tree of the tag and the toolchain seed on `cache.modus.systems:5010` ([../infrastructure/cache_publication.md](../infrastructure/cache_publication.md)). It checks that the output trees name each module file of the release boot image by its hash. Then it signs one realisation for each module recipe of the release with the cache signing key, and puts each after its output closure: an estimate of 130 realisations, whose cost layer 3 of [module_descriptions.md](module_descriptions.md) measures. It holds no other key, as today.
- **A failed job `cache`** leaves the release published, as today. Until a new run of the job, a lexicon on that release builds the modules that it needs or uses the realisations of the release image ("The running system").
- **The release notes** give the tag, the commit and the tree hash of the source of the tag.

#### A consumer obtains a module

For `modus.catalog.modules.console` or `modus.catalog.c.module(here(), "tool.c")`, the evaluation gives a recipe hash. The command that needs the module (`recipes.build`, `plans.apply`) follows the substitution policy ([recipes.md](recipes.md), "The substitution policy"):

1. **The local store** holds a realisation of the recipe: the machine uses it, and reads the entry.
2. **A source of the policy** gives `Realisation(R)` signed by a key that the policy trusts. The system plan trusts the cache signing key of the publisher. The machine then fetches the node of the output tree and the entries that it needs, each checked by its hash, and not the whole tree.
3. **Else the machine builds.** A local build of a module recipe builds that module and each import that has no realisation, each in the guest builder: the fetch of the toolchain seed and of the trees that the recipe names, the compile of one module, and a guest with the memory that one compile needs. A machine whose budget does not hold that guest refuses with `Memory_Past_Bound`. The size of the seed and the time of the build are measures that the layer of the catalog states. A recipe of `c.module` builds natively from the realised C tools.

- **A realisation signed by a key that the policy does not trust is refused** with `Untrusted_Signer`. The machine does not keep it, the log names the signer, and the machine asks the next source, then builds. With `Cache_Only`, it refuses with the recipe named.
- **Two builders of one recipe give one output.** The check `reproducibleCheck` of the flake builds the system twice on two builders and compares the hash of each module, and a release waits for it. In mode `Verify`, a realisation that differs from the local build is the log fact `Realisation_Disagreement`.

#### The running system

- **The boot image names its source.** The build writes the resource `modus_source` into the boot image: the tree hash of the source of modus, the realisation of each module recipe of the boot image with no signature, and the objects of the source that the evaluation of `catalog` reaches (`lexicon.lex`, `images.lex`, each `module.lex` and the tree nodes above them). Each is a function of the source tree and of the toolchain seed, so the boot image stays reproducible.
- **Its realisation needs no key of the cache.** The system description covers the resource, and the boot program checks it at the start. So `recipes` keeps these realisations in its local store with the origin `Boot_Image` and no signer: its trust is the signing key of the system that the machine started. The mode `Build_Only` does not use it.
- **A release volume adds the identity of the tag.** The release command writes the resource `release_source` into the release volume: the commit, the version, the hash of the signed tag object and the public key that signed the tag. The boot image of the build stays a function of the tree, and a test volume has no such resource.
- **The transient catalog** of the console is `catalog` of the declaration whose tree `modus_source` names.

### `declaration(blake3:…)` names a source of modus, not a catalog alone

`declaration(blake3:<tree hash of the source of a release>)` gives the lexicon of modus at that release, and `old.catalog` reads its catalog. An evaluation fetches only the objects that it reaches, so the whole source costs nothing that a record of the catalog alone would save. A record of the catalog alone is refused ("Refused forms").

### `lexicons.new`

`lexicons.new("tool", about = "Counts the words of a text.", license = "MIT")` writes `lexicon.lex` and `pins.lex` in a new store:

```
lexicon {
  about   = "Counts the words of a text.",
  license = "MIT",
  source  = here(),
  inputs = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:…),
  },
  outputs = {
    default = described(modus.catalog.c.module(here(), "main.c"),
                        { about = "Counts the words of a text." }),
  },
}
```

The input names its place and its key, and the pin names the release that the machine runs: its commit, its signature and the tree of its source, from the resources `release_source` and `modus_source` of its image.

- **No network.** The evaluation reads the objects of the source that the image holds, and each module of the catalog substitutes from the realisation of origin `Boot_Image`. `lexicons.new` opens no connection and builds nothing.
- **A build with no release.** A volume with no `release_source` (a build of a developer, a test volume) gets `modus = declaration(blake3:<tree hash>)` from `modus_source`. That input needs no pin.

### The value of a lexicon is its outputs

- **A lexicon file** is `lexicon { source, inputs, outputs, development }`, with the fields of its metadata ([lexicon_metadata.md](lexicon_metadata.md)).
- **Its value** is the record `outputs`: `recipes.build(tool.default)`, and an input reads `lexpkgs.zstd`.
- **Three fields of a lexicon reference are no outputs.** `x.inputs` gives the record of the input values of `x`, and is the place of an override. `x.source` gives its tree. `x.outputs` is refused with `Outputs_Read`, and the sentence gives `x.<output>`. An output named `inputs`, `source` or `outputs` is refused with `Output_Name_Reserved`.
- **`development` is read by `lexicons.enter` only.** It is no output, and `x.development` names an output of that name. Only the active `lexicons` connection can ask `recipes` to resolve a development entry. Recipes uses local realisations and the boot image, without a network request or a call back to Lexicons. The entry must name a blob whose hash matches a verified executable module in the boot image. An entry name alone cannot identify executable code.
- **A `with` on the outputs** (`lexpkgs with { zstd = … }`) is the replacement of one field of the record. The other outputs do not read the new value: outputs have no self-binding. A change that other outputs must see is an input override.

### Development modules

A declaration keeps a module file reference or a recipe hash with its output entry name. The declaration owns the name because the evaluation buffer can be reused. The tree format bounds each name. A recipe alone selects no file.

Only entry into a console needs the module bytes. The caller resolves each output entry before consent. Both forms use the module file hash for the grant and its generated name. Two entries can name the same file, so check for duplicates again after resolution. A missing entry or a repeated file gives no session specification. The declaration keeps its original references for the next call.

### The names of a lexicon

| Name | Value |
|---|---|
| `inputs` | for each input, its value: the declaration of its pin, with its overrides |
| the name of each input (`modus`, `lexpkgs`) | `inputs.<name>` |
| the names of the evaluation (`lexicon`, `plan`, `declaration`, `github`, `git`, `archive`, `github_release`, `here`, `import`, `module`, `recipe`, `linux_build`, `store`, `map`) | as in [declarations.md](declarations.md), "Lex: the console with eight forms of grammar and the names of the evaluation" |

- **The order of a lookup.** A `let` binding or a parameter hides a name, as today; then the names of the evaluation; then the input names.
- **`linux_build` is a name of the evaluation.** It gives a recipe of the guest builder, which the service `recipes` holds ([recipes.md](recipes.md), "The guest builder in the service"). The lexicon of modus makes its catalog with it, so no catalog can give it, as for the source functions.
- **An input with the name of a name of the evaluation is refused** with `Input_Name_Reserved`. Such an input gives `github` or `here` two meanings in one file.
- **The input names are known with no force of a value**: they are the fields of the shape of the record `inputs`. A name that is no input is refused with `Unknown_Name` and the nearest names.

### A lexicon is a fixpoint over its inputs

A declaration reference R is a tree hash T and a list of overrides O1 … On, in order. Its value:

1. The evaluator reads the root expression E of the declaration of T, and binds `inputs` to one thunk I of R.
2. The lexicon record of R is L = E with O1 … with On. Only L is a record that a reader sees: E alone is never forced as the value of R.
3. I is the record of the inputs of L: for each field n of `L.inputs`, an input source becomes the declaration of its pin, and a declaration value stays itself.
4. Each field of L that reads `inputs`, or an input name, reads I, so it reads the inputs after the overrides. The value of R is `L.outputs`.

So each output of a lexicon is a function of the field `inputs` of the same record. This is the late binding of `.override` in Nix, with no `fix` in the language: one binding, `inputs`, for each declaration reference.

- **Laziness.** Each step forces only what is read. `lexpkgs.zstd` forces the pin of `lexpkgs`, never the other inputs.
- **A cycle stops.** A thunk that its own computation forces again stops with `Cycle_Detected` at the name that closes it, across declarations too.
- **`with` keeps its meaning.** It replaces a field of `L.inputs`. The outputs read the new input because they read the name `inputs`, not because `with` computes them again.
- **An override goes through a declaration reference only.** A `with` whose path starts with `inputs`, on a lexicon record that the same evaluation made, is refused with `Input_Override_Not_Reference`. Its outputs read the `inputs` of their own declaration, so the result holds one input and the outputs of another.

### The override

- **The form.** `x with { inputs.modus = modus }` is `x with { inputs = x.inputs with { modus = modus } }`: a nested replacement that keeps the other fields of `inputs`.
- **The grammar is built.** The parser reads a dotted path as the name of a `Literal_Field` on the right of `with`. It refuses a path written twice with `Literal_Field_Twice`, and a path with its prefix in one literal (`inputs = {…}, inputs.modus = …`) with `Literal_Path_Conflict`. A dotted path outside the right of `with` is refused. `lex_parser` does not change.
- **The change of the evaluator.** A segment of a path that meets an input source or a declaration reference does not force it. The rest of the path becomes one override of that reference, after the overrides that it holds. The check runs when the reference is forced, with the place of the `with`.
- **A source with overrides keeps its origin.** A source expression has no pin name until a declaration binds it to an input. Keep the override thunks with that source. Resolve the parent pin before checking the child names. The source metadata still describes the original download. Only the resulting declaration reference carries the resolved replacements.
- **Forwarded outputs keep two identities.** If the child returns an input as its entire output, both records share field thunks. They need distinct record identities. Otherwise the query cache can follow the child back to itself when it hashes the replacement.
- **The refusals.** A segment that the record does not have, at depth 1 (`inputs`) or at depth 2 (an input that the sub-lexicon does not have), is refused with `Field_Unknown`, the path, and the fields that the record has. A segment through a value that is no record is refused with `With_Kinds`. Nothing is forced past the refusal.
- **The value of an override** is an input source or a declaration value (an input of the parent, a field of one, a `with` on one). A function at any depth of that value is refused with `Function_In_Override`, unless a declaration reference holds it: the function `c.module` of a catalog is in a declaration that a hash names. A function of the parent has no hash, so the identity of the reference cannot hold it.
- **One check for each use.** Reading an input forces its replacement. Writing or hashing a whole reference forces each replacement in order. All three paths reject a plain record, even when it has the same fields as the outputs.
- **Nested overrides are nested paths.** `lexpkgs with { inputs.gt.inputs.modus = modus }` reaches an input of an input.
  Pass the suffix down before reading the intermediate declaration's outputs. The outputs can forward the replaced input directly. For a call to `declaration`, only the call that supplies the field receives the suffix. A call in one of its arguments belongs to that argument. Keep the original path for the parent pin, the reference identity and the serialized reference.
- **The order.** The overrides of a reference apply in order, and a parent adds its overrides after those of the sub-lexicon. The outermost override is the last, and it decides.

### The worked example

The examples of this section leave out the fields of the metadata, `about` and `license`, which each lexicon has ([lexicon_metadata.md](lexicon_metadata.md)).

```
// kiln/lexicon.lex
lexicon {
  source = here(),
  inputs = {
    modus   = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:3b6a…),
    old     = declaration(blake3:9f2c…),        // the source of an older release of modus
    lexpkgs = github("sachahjkl/lexpkgs") with { inputs.modus = modus },
  },
  outputs = {
    default = lexpkgs.lua,
    zstd    = lexpkgs.zstd,
    probe   = modus.catalog.c.module(here(), "probe.c"),
    probe_on_old = old.catalog.c.module(here(), "probe.c"),
  },
  development = { modules = [lexpkgs.lua.module], stores = [store("kiln", .Read | .Write)] },
}

// lexpkgs/lexicon.lex
lexicon {
  source = here(),
  inputs = {
    modus = github("sachahjkl/modus", tag = "v0.116.0", signed_by = ed25519:3b6a…),
    gt    = github("sachahjkl/gui_toolkit") with { inputs.modus = modus },
  },
  outputs = {
    lua  = modus.catalog.c.module(here(), "lua/onelua.c"),
    zstd = modus.catalog.c.module(here(), "zstd/zstd.c"),
    view = gt.window,
  },
}
```

- **Two catalogs.** `kiln` builds `probe` with the catalog of the newest signed release of modus, and `probe_on_old` with the catalog of an older release. `old` is the lexicon of modus at that release, named by the tree hash of its source in its release notes. Each `c.module` is a recipe whose C tools are the module recipes of its release, so `probe` and `probe_on_old` have two recipe hashes, and each substitutes from the realisation of its own release.
- **The override.** `kiln.zstd` forces `inputs.lexpkgs` of `kiln`: the reference (the tree of the pin of `lexpkgs`, override `inputs.modus = modus`). In it, `modus` of `lexpkgs` is the modus of `kiln`, not its own pin at `v0.116.0`. That pin is not read, and its tree is not fetched. `lua` and `zstd` get the builders of the catalog of `kiln`.
- **Two levels.** `gt` of `lexpkgs` has the override `inputs.modus = modus`, where `modus` is the input of `lexpkgs`: the modus of `kiln`. The modus of `kiln` reaches `gt` through the override that `lexpkgs` wrote, with nothing more in `kiln`.
- **The outermost decides.** If `kiln` also writes `inputs.gt.inputs.modus = other` on `lexpkgs`, the reference of `gt` holds two overrides of `inputs.modus`, that of `lexpkgs` then that of `kiln`: `other` decides.
- **No `outputs.`** `lexpkgs.lua` and `lexpkgs.zstd` read the outputs of the sub-lexicon directly.
- **The rights.** `.Read | .Write` is one set of the rights of a store ([flag_sets.md](flag_sets.md)).

### What is hashed

- **The identity of a declaration reference** is a BLAKE3 hash in the derive-key mode, with the context `modus declaration reference v1`, over its tree hash and the canonical encoding of its overrides in order. A declaration value in an override is encoded as its own identity. The chain of field names is not part of it.
  The cache hashes the tree, the little-endian 32-bit override count and each pair of path and child identity. The path includes `inputs.` and starts with its little-endian 32-bit byte length. The cached height includes the reference itself, so reuse cannot bypass the output depth limit.
- **One identity is one value.** An evaluation keeps one set of thunks for each identity, and the query cache keys its entries by it.
- **One sub-lexicon at two places is two values.** The same tree with two lists of overrides has two identities and two sets of outputs. The plan names the recipes of both.
- **The output of an evaluation writes an input as a declaration reference**: the tree hash and its overrides, never the forced record. A forced catalog holds a function, which no output holds: this is why `inputs = { modus = catalog }` was refused with `Unserializable_Value`.

### What `pins.lex` records

`lexicons.pins` and `lexicons.inputs` expose the source kind with the git commit or the archive hash. A tree alone cannot establish which archive produced it. A tree-only change also breaks the binding to a branch commit. Refuse it for an archive pin or a branch in either the declaration or the pin.

Only the service can move an archive pin after `source_archive` verifies the archive. The selected pin must still name the resolved address. The service stages both nonzero hashes together and publishes them only after the store accepts the whole lexicon. A repack changes only the bytes line. The diff names a line only when exactly one line changes. Identical pins need no write.

An archive address must also pass the request reader's character and
percent-escape checks. A pin cannot authorize an unusable request.

- **One pin for each input source that needs a resolve.** Each pin has an `address` and a `tree`. A git pin adds `commit`, `branch` for a branch, `tag` for an explicit tag, `version` for `newest_tag` and `signature` for a signed input. An archive pin adds only `bytes`, the BLAKE3 hash of the downloaded archive. The two hashes distinguish a repacked archive from a change to the unpacked tree. Evaluation checks the archive address against the declaration before it reads the tree. It never fetches the archive.
- **No pin for `declaration(hash)`**: the hash is its own pin.
- **The pin of modus names its source.** It holds the commit, the version, the signature and the tree of the source of modus. It names no catalog file and no module hash: the catalog follows from the tree.
- **No line for an override whose value is a declaration value.** `lexicon.lex` shows the override, and the pins of the parent already fix each value that it names.
- **A nested pin for an override whose value is an input source.** The parent resolves it, so the pin is in the `pins.lex` of the parent, under the path of the override:

```
{
  lexpkgs = {
    address = "https://github.com/sachahjkl/lexpkgs",
    branch = "main",
    commit = "a2fced8cfaca4c44b980fabed8702575b2a9558e",
    inputs = {
      zstd = {
        address = "https://github.com/facebook/zstd",
        commit = "f8745da6ff1ad1e7bab384bd1f9d742439278e99",
        tree = blake3:…,
      },
    },
    tree = blake3:…,
  },
  modus = {
    address = "https://github.com/sachahjkl/modus",
    commit = "…",
    signature = blake3:…,
    tree = blake3:…,
    version = "0.116.0",
  },
}
```

A source carries no pin until a named input binds it. Each binding keeps
its own parent pin with the override thunks. Two inputs can share the
same source and tree but give the same override different pins. The
evaluation cache must distinguish those bindings. The portable identity
still uses the resolved child references, never process-local record IDs.

A source override reads only its named child in the parent pin's
`inputs`. Neither a sibling nor the replaced lexicon's pins can supply it.
An absent nested tree is an object request, never a request to fetch a
root source of the same name.

A stored declaration needs the paths of its source overrides even
when none of the outputs use them. The evaluated source carries an
`overrides` record. Its keys are paths relative to that source, such as
`gt.inputs.modus`. A declaration replacement has no pin. Keep only the
effective source replacements, so a hidden source cannot authorize a pin.

Before resolving an update and again before publication, compare the
pins against those paths. The host checks the same records. Each path
must reach a pin under its own parent. Each nested pin must be a step of
a path. A common prefix can serve several paths. Match the source at the
leaf, including its address and Git reference. A missing root without
overrides is allowed during the first update. Reading and inspecting
a mismatched pair remains possible; updating it must not write the store.

The two canonical writers walk nested records in field order. The reader
borrows each nested record from the checked binary output. A loaded
lexicon owns the bytes beyond the read and reconstructs the views after
reload. The byte budget and evaluation depth bound the tree; the number
of top-level pins does not bound the number of descendants.

- **The `pins.lex` of a sub-lexicon** is an entry of its tree, so its tree hash covers it. The evaluation reads it for each input that no override replaces.
- **No derived hash.** The identity of a reference, the hash of a recipe and the tree of an output follow from the two files and the trees that they name.
- **One form of the pins.** The canonical pins form of [../infrastructure/host_pins.md](../infrastructure/host_pins.md), "The canonical pins form", with the fields above and the nested `inputs`; only the host tier writes `nix_archive_hash`. The one evaluator reads it, the service `lexicons` takes the pins as the typed output of the evaluation process, and its parser `pins_lex_parse` and the fields `source` and `ref` go. One writer, in a contract package that the tool and the service share. `modustool lex lint` gives no `empty_record` for a record that is the whole value of its file: `{}` is the pins of a lexicon with no input.

### The evaluation reads the trees that it reaches

The console keeps the bundle table in a separate arena. It grows in place as files, boot objects and fetched objects arrive. Paths and fetched bytes use another arena so they cannot interrupt the table. Both commit pages from the console budget. The validated boot table already has unique keys. Only entries from before the import can overlap it.

The bundle uses 32-bit byte offsets. A catalog contains many files and binary objects, so the text limit for one declaration cannot bound the bundle. The console pays for the encoded bytes. The call host pays for a private copy and the evaluation workspace.

The evaluator reports a missing object as `Tree_Absent` with its hash. Two exceptions identify a forced input of the root lexicon by its exact name. For `Archive_Absent`, the declared address must match the pin and both hashes must be nonzero.

For `Git_Absent`, only a genuine `git` or `github` call with an explicit branch or tag and no `path` argument can request a fetch. The four fields of the pin bind the exact HTTPS address and reference to a nonzero commit and tree. Other pin forms can still supply local trees. The evaluator never fetches a source.

The console selects that name from the same immutable bundle. It sends the commit and tree to `recipes.fetch_git`, never the branch. A branch can move between evaluation and download. Only one Git reference with both expected values permits a retry.

The name comes from the forced input, never from a search for a matching tree hash. Unused inputs can share that hash. Direct references, inputs of sub-lexicons and missing child objects still give `Tree_Absent`. Each retry adds at least one object, so the reachable objects bound the number of retries.

### `here()` is the tree of its own declaration

`here()` gives the tree of the declaration whose text holds the call. One evaluation now holds several declarations, so one `here()` for the whole evaluation gives the tree of the parent to a sub-lexicon. So a function of a catalog that builds from a source takes that source as an argument: `modus.catalog.c.module(here(), "tool.c")`.

- **A function keeps the tree of its text.** A function of a sub-lexicon that a parent calls gives the tree of the sub-lexicon: the call is in the text of the sub-lexicon.
- **An imported file is in the tree of the declaration that imports it.** `import("parts.lex")` in a sub-lexicon reads `parts.lex` of the tree of the sub-lexicon, and a `here()` in it gives that tree. The names of the lexicon, `inputs` and its input names, are of the text of `lexicon.lex` only: a file that it imports reads none of them, so a file means one thing whoever imports it, and a function of it takes what it needs as an argument.

### The evaluation of a declaration reference

- **The tree source.** The evaluation reads the objects of a tree through its loader, each by its hash: the node of a tree (`Tree_Node`, a canonical tree node of the storage, with its parts) and a file (`Blob`). The evaluator reads `lexicon.lex`, `pins.lex` and each imported file by a walk from the node of the tree, one name of the path at a time, so a file is in a tree only when the nodes of that tree name it. The bundle of the evaluation process holds such objects as entries keyed by their hash, and `bundle_validate` refuses an entry whose bytes do not give its hash (`Bad_Object_Hash`). A missing object stops the evaluation at the line that reached it (see “The evaluation reads the trees that it reaches”). On the host, the tool gives the tree of the files that git tracks in the repository, as the flake sees them.
- **`declaration(blake3:T)` is the lexicon of the tree T**, its file `lexicon.lex`, as a reference with no override. It no longer names one file by the hash of its bytes.
- **The root of an evaluation is a lexicon file, not a reference.** Its value is the lexicon record: the service `lexicons` reads its `source` and its `development`, and the tool its `inputs`. Its input names read its own `pins.lex`, beside it in the folder of its loader. A reference gives its outputs.
- **An input source is a record of its kind and its arguments**, `{ kind = "github", repository = "sachahjkl/lexpkgs", branch = "main" }`, which only a source function makes. The output of an evaluation writes it as that record, so the host tier reads the inputs of `lexicon.lex` with no catalog. A record that the text writes with the same fields is no input source.
- **An input value.** The evaluator forces the field of `inputs` of the lexicon: a declaration value stays itself, an input source becomes the declaration of its pin, and any other value is refused. A source with no pin is refused with `Input_Not_Pinned`, and a pin with no input with `Pin_Not_Declared`, at the first read of the pins of the declaration. Each input value is computed once for each declaration; an input that its own computation reads again stops with `Cycle_Detected`.
- **`inputs` is lazy.** The name `inputs` and `x.inputs` give a record whose fields are the input values, each forced when it is read.
- **The reserved names.** An input named as a name of the evaluation, or named `inputs`, is refused with `Input_Name_Reserved`: `inputs` names the record of the input values. An output named `inputs`, `source` or `outputs` is refused with `Output_Name_Reserved` when the outputs are read.
- **The output of an input value** is the record `Declaration_Ref`: the tree hash and the count of the overrides, 0 until the overrides come. An evaluation never writes the forced outputs of a sub-lexicon.

### `lexicons.update`

- **The resolve follows the reads.** `lexicons.update` forces each input. An input whose pin is absent is resolved when the evaluation first reads it, once, and a cycle between two inputs stops with `Cycle_Detected`.
- **`lexicons.update(kiln, inputs.modus)` moves one input**: the lines of its pin. Each sub-lexicon that the parent overrides with that input follows it; the `pins.lex` of each sub-lexicon does not change.
- **`lexicons.update` and `modustool pins check` force each override**, so a path that names no input is refused before any write.

### The release pointer

The release pointer stays what a release signs and puts on the object cache, which `modustool cache-get … release` checks. No form of Lex follows it: a signed tag with `newest_tag` and `signed_by` gives the newest release, the key in the file and a version that never goes back. A source with no git host (a machine that reaches only an object cache) is a later source function that names the address of the cache and the key in the file, when a lexicon needs one.

## Refused forms

- **Channels (`follow(publisher, name)`, `release("modus")`, the channels of Nix).** The newest state of a name that the machine looks up. Two machines with two subscriptions give one file two meanings.
- **A global table of publisher keys (`keys`).** Two machines with two tables accept two sets of inputs for one file. The key is written beside the input.
- **A registry of names, as the flake registry of Nix (`nixpkgs` with no address).** A name that a table of the machine, or a server, turns into an address. A lexicon writes the address.
- **The `follows` of Nix by name (`inputs.x.inputs.nixpkgs.follows = "nixpkgs"`).** A path inside a text, a second grammar that the resolver reads, checked at the resolve and not at the evaluation. It names an input of the parent only, never a value such as `modus.catalog with { … }`.
- **The transient catalog in a lexicon.** With it, a system update changes every lexicon with no line changed.
- **The source functions as functions of a catalog input.** The input that gives the catalog must be declared before any catalog exists.
- **An implicit share of an input of the same name** between a parent and its sub-lexicons. It is shorter, but a sub-lexicon then changes its modus with nothing written.
- **An override registry outside Lex**, such as a table of the service `lexicons` or a file `overrides.lex`. A second place for an input, which the review of `lexicon.lex` does not show, and which the tree hash of the lexicon does not cover when it is in a store.
- **A deep merge (`merge_deep`) for an override.** It adds a field that does not exist, so a wrong input name becomes a new input in silence.
- **The shallow `with { inputs = { modus = … } }`.** It removes the other inputs of the sub-lexicon, and checks one name only.
- **One value for one sub-lexicon reached twice with two overrides**, the merge of a diamond. With it, one of the two overrides changes in silence.
- **The derived hashes in `pins.lex`.** A second record of a fact that the files give.
- **`fix` or `rec { … }` in Lex.** One late binding, `inputs`, covers the need.
- **`x.outputs.zstd` beside `x.zstd`.** Two paths to one value.
- **The lock as `lexicon.pins.lex`.** The name of the folder already says whose pins they are; `pins.lex` is shorter, and the host tier already reads it.
- **One `here()` for the whole evaluation.** With it, a sub-lexicon reads the tree of its parent.
- **A function of the parent in an override.** It has no hash, so the identity of the reference cannot name it.
- **A key in a text (`signed_by = "ed25519:…"`).** A grammar inside a text, which the evaluator does not check.
- **A `catalog.lex` of module hashes, committed in the release commit.** It puts results of a build in the source, it makes `modustool ship` run a release build, and the release must stop when a second build differs from the file. It is also a mechanism of its own beside the recipes and the caches, which already state a result.
- **The catalog as a file of the release assets only.** No lexicon names it by the hash of a source, the host of the downloads becomes its place, and it is again a file of results beside the realisations.
- **A catalog repository separate from modus.** The catalog lists what the build of modus produces, so its recipes change with the source of modus, in the same commit. A second repository moves apart from it. Another catalog is another lexicon, whose outputs read `modus.catalog`, as `gt.overlay(modus.catalog)` does.
- **A record of the catalog alone, named by its hash (`declaration(blake3:<catalog>)`).** A second identity of a value that the source of modus already names. It needs a writer at each release, and its functions (`c.module`) have no serial form (`Unserializable_Value`).
- **One system recipe for the whole build.** A one-line change rebuilds and re-signs the whole system, and a consumer of one module fetches or builds the whole system. The reason that chose it, the imports of each module in Lex beside the table of the tool, disappears when `module.lex` is the one description ([module_descriptions.md](module_descriptions.md), "Refused forms").
- **A realisation signed by the cache signing key inside the boot image.** The job that builds the image never holds that key. The system description already covers the image, and the boot program checks it.
- **A check in the release workflow that compares a committed catalog with a second build.** A release then stops for a fact that a recipe already fixes. `reproducibleCheck` compares two builders before any release.

## Subtle points and hazards

- **`modus` and `inputs.modus` are one value.** The input name is a short way to read `inputs`.
- **A sub-lexicon tested alone and as an input gives two values** when its parent overrides it. Its own checks test the first one.
- **The first update of an input of modus resolves the whole source tree** to hash it. Later evaluations, here and on other machines, fetch only the objects that they reach.
- **A key that a publisher replaces** changes `signed_by` in each lexicon that names it: a review shows it as one line. The key of the tags of modus is in its release notes.
- **A later name of the evaluation refuses a lexicon with an input of that name.** Such a name comes with a release and its changelog fragment.
- **The realisation of a release is a claim of its publisher.** Its signer says who built it, not that the build is right. `reproducibleCheck` compares two host builders; the tier 2 of the bootstrap compares the host build with the native chain.
- **A move of the toolchain seed moves each recipe of the catalog.** The outputs stay when the new toolchain gives the same bytes; the realisations are new.
- **A local build of one module builds its imports that have no realisation.** A change of the source library re-keys each module, so a machine on a commit with no release builds the modules that it needs. A machine that cannot pay it uses `Cache_Only`, or the realisations of its boot image.
- **The catalog of the running system needs no cache.** The realisation of origin `Boot_Image` covers each module that the machine already holds. A module of another release needs that release's realisation, or a build.
- **The host tier** writes `modus = github("sachahjkl/modus", …)` in the `lexicon.lex` of this repository only when a host build needs the catalog of a release; it reads `github` as a name of the evaluation, as modus does.

## The tests that must break the design

Each test gives an input that the design must refuse, and checks the refusal, its place, and that no pin and no output was written:

- **An override of an input that the sub-lexicon does not have** (`inputs.modsu`): `Field_Unknown` at the place of the `with`, with the inputs of the sub-lexicon, at the evaluation, at `lexicons.update` and at `pins check`.
- **A path through a value that is no record** (`inputs.modus.catalog.release.x`): `With_Kinds`.
- **The same path twice, and a path with its prefix, in one `with`**: `Literal_Field_Twice` and `Literal_Path_Conflict`, before any force.
- **A cycle between the overrides of a parent and of a sub-lexicon**: `lexpkgs` has the output `used = modus`, and the parent writes `modus = lexpkgs.used` and `lexpkgs = github(…) with { inputs.modus = modus }`; `Cycle_Detected` at `modus`.
- **Two overrides of one sub-lexicon at two depths**: `lexpkgs` overrides `gt` with its `modus`, and the parent overrides `inputs.gt.inputs.modus` again; the outermost decides, and the reverse order of the two writes gives the other value. One sub-lexicon reached by two paths with two overrides gives two identities and two recipe hashes.
- **An overridden input whose pinned hash changes**: `lexicons.update(kiln, inputs.modus)` moves the lines of one pin of `kiln`, the recipe of `kiln.zstd` changes, the `pins.lex` of `lexpkgs` is not read for `modus`, and the tree of its own `modus` pin is never fetched.
- **A function in the value of an override** (`inputs.modus = { catalog = { c = { module = (s, p) => p } } }`): `Function_In_Override`. The same function inside a declaration given by its reference is accepted; that case comes last.
- **`catalog`, `follow(…)` or `keys` in a lexicon**: `Unknown_Name`, with the sentence that names the input form.
- **`x.outputs`, and an output named `inputs`**: `Outputs_Read` and `Output_Name_Reserved`.
- **An input named `here`**: `Input_Name_Reserved`.
- **`with { inputs.modus = … }` on a lexicon made in the same file**: `Input_Override_Not_Reference`.
- **A signed input whose pin names an unsigned commit**: the fetch refuses it, and nothing is written.
- **`newest_tag` when the host shows only a tag older than the pin**: `lexicons.update` refuses it, and the pin does not move.
- **`github("o/r", branch = "a", tag = "b")`**: refused, with the two references.
- **`here()` in a sub-lexicon** gives the tree of the sub-lexicon, never the tree of its parent.
- **A realisation of a module recipe signed by a key that the policy does not trust**: refused with `Untrusted_Signer`, not kept, the signer named in the log; `Cache_Only` then refuses with the recipe named, and that module is not delivered.
- **A realisation whose output tree has no entry that the catalog reads** (`modules.consol`): refused with `Entry_Absent`, the recipe and the name, and no module is delivered.
- **A toolchain seed whose bytes do not give its pin**: the fetch refuses it. The check `toolchain` of the flake fails when the store paths of the toolchain do not give the pin.
- **A boot image whose `modus_source` changed by one byte**: the boot program refuses the system description, and no realisation of origin `Boot_Image` exists.
- **The hash of each module recipe that the job `build` writes**, against the hash that `declaration_eval` gives on modus for the same tree: one conversion of a recipe, so one hash, or the release stops before the job `cache`.
- **`lexicons.new` on a machine with no network**, last: it writes the two files, `modus.catalog.c.builder` substitutes from the boot image, and no connection opens.

## The layers

Each layer adds one capability to a system that works:

1. The rename: `lexicon`, `lexicon.lex`, the service `lexicons`, and the glossary, in the code and in the guides.
2. The evaluator: the binding of `inputs`, of the input names and of the pins of each declaration reference; the value of a lexicon as its outputs; `declaration(…)` through the pins; `here()` of each declaration; the output of an input as a declaration reference; `Tree_Absent`; the source functions as names of the evaluation that give an input source; the refusal of `catalog` in a declaration, and the lexicons of `src/outside/lexicons` that read `modus`.
3. The catalog as recipes, in the layers of [module_descriptions.md](module_descriptions.md): `module.lex` in place of the table of the tool; an output entry as an input of a recipe; `linux_build`; the lexicon of modus with the toolchain seed, one recipe for each module and `catalog`; the check `toolchain` of the flake; the resources `modus_source` and `release_source`; the realisations of origin `Boot_Image`; one realisation for each module recipe that the job `cache` signs and puts. It needs the binding of `inputs` of layer 2, since the lexicon of modus reads its seed.
4. `signed_by` and the default branch of the source functions, `lexicons.update` that resolves them, and `lexicons.new`.
5. The overrides through declaration references, with their nested pins.
6. One form, one reader and one writer of `pins.lex`.

## State

Built: the dotted path on the right of `with` in the parser and in the evaluator, for records; the canonical pins form and `modustool pins` of the host tier; one reader and one writer of `pins.lex` in the contract package `lexicon_pins`, which the tool and the service `lexicons` share, the service with the evaluation of `pins.lex` in place of its own parser (layer 6, less the nested `inputs` of an override, which come with layer 5).

Built, layer 3, the part of the module recipes ([module_descriptions.md](module_descriptions.md), "State") and machine builds over the catalog of modus: `lexicon.lex` at the root gives the output `catalog`, one module recipe for each `module.lex` and `c.module`, and the output `lexicons`, which gives collatz, db_browser and store_explorer the lexicon of this tree as `modus` (decision 11); the tree source of objects (decision 12), with `subtree`, `entries` and `field`; the output entries of a recipe; the resource `modus_source` (`modus:contract/modus_source`, `MODUSSRC` v1) packed into each boot image with the tree hash of modus, the reached source objects of `catalog`, and the unsigned `Boot_Image` realisations of each boot-image module recipe; `recipes` serving `Boot_Image` realisations (skipped by top-level `Build_Only`) and `recipes.fetch_object` for local and remote tree/blob objects; `declaration_eval` taking its input bundle in a lent read-only memory object; `recipes.build_lexicon` and `lexicons.install` resolving `Tree_Absent` from `modus_source` and `recipes.fetch_object` so `collatz`, `db_browser`, and `store_explorer` evaluate and yield a module on a machine again; source and declaration overrides, nested input paths, and parent pins that survive store reloads; `modustool lex eval <file> [<field path>]` over the tree of the repository. The catalog declarations of each build, `build/catalog.lex` and `build/catalog_release.lex`, and their generator are removed: no file of the hashes of results remains, in the repository or in `build/`.

Left: the toolchain seed, `linux_build` and the boot images as recipes (layer 3 of [module_descriptions.md](module_descriptions.md)); the resource `release_source` and the transient catalog of the console through `modus_source`; `signed_by` and the resolve of the source functions on modus (layer 4); the release volume adds three resources, and no `release_source` ([../infrastructure/release_image.md](../infrastructure/release_image.md), "What the release command refuses"); the catalog of a release is not published.

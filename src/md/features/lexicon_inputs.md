# Lexicon inputs: sources named in the file, outputs as the value, and input overrides

A lexicon names where each of its inputs comes from in its own file, and pins each one in `pins.lex` beside it. The value of a lexicon is its outputs. A parent lexicon gives a sub-lexicon another value for one of its inputs with `with`, in its own two files: the value of a lexicon is a fixpoint over its own inputs, so an override changes each output that reads the input.

The terms Lexicon, Sub-lexicon, Transient catalog, Input source, Source function, Input override and Pin are in [`docs/glossary/code.md`](../../../docs/glossary/code.md), with Catalog declaration, Declaration input and Declaration reference. The declarations, `with`, the thunks and the pins are in [declarations.md](declarations.md); the sources over HTTPS are in [sources_over_https.md](sources_over_https.md); the host tier of the pins is [../infrastructure/host_pins.md](../infrastructure/host_pins.md); the operator `|` of the rights is in [flag_sets.md](flag_sets.md).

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

1. **No channel and no global name.** [declarations.md](declarations.md) had `follow(publisher, name)`, a table `keys` of the principal, and `catalog` as the catalog of the machine in a project. Each one is a name that the machine resolves, so a lexicon was not self-contained. They are removed from a lexicon. A signed input writes its key beside it (`signed_by`), and the catalog of modus is the output `catalog` of the lexicon of modus. The release pointer stays the record that a release signs on the object cache; no form of Lex follows it ("The release pointer").
2. **The source functions are names of the evaluation.** [declarations.md](declarations.md) refused "`git(...)` as a word of Lex, or a kind of source in `projects.update`", and put each kind of source in a module of the catalog. A catalog is now an input, so a function of a catalog cannot declare the input that gives that catalog: `modus = github(…)` then reads `modus`. The nearest form: `github`, `git` and `archive` are names of the evaluation, as `declaration` is, and the service `lexicons` holds their resolvers. A new kind of source is a new name in a release of the system. The meaning of an input does not depend on the resolver: the pin holds the tree hash, which the fetch checks.
3. **A project is a lexicon.** The function `lexicon { … }`, the file `lexicon.lex` beside `pins.lex`, and the service `lexicons` (`lexicons.update`, `lexicons.enter`, `lexicons.new`, `lexicons.inputs`). The code keeps the names `project` and `projects` until the first layer of this design renames them.
4. **The value of a lexicon is its outputs.** `lexpkgs.zstd`, never `lexpkgs.outputs.zstd`.
5. **A self-binding of `inputs`.** A record literal has no self-binding, so a bare `modus` inside `inputs = { … }` names nothing. The nearest form: the evaluator binds the name of each input to its value ("The names of a lexicon").
6. **A re-evaluation by `with`.** `a with b` keeps each other field of `a`. The nearest form: `with` keeps its meaning, and the late binding is in the name `inputs`, which the evaluator binds to the record after its overrides ("A lexicon is a fixpoint over its inputs").
7. **The parent does not record the hashes that an override gives** in its `pins.lex`: they follow from the files. It records each resolve, the resolve of an override too ("What `pins.lex` records").

## The chosen form

### The transient catalog is in the console only

In mode `console`, `catalog` is a declaration reference to the catalog declaration of the release that the machine runs. A system update changes it. A plan that a principal writes at the console reads it, and the applied plan records its hash. In a declaration, `catalog` is no name: a lexicon that reads it is refused with `Unknown_Name`, and the sentence names the input of modus to write in its place.

### An input names where it comes from

An input source is one of:

| Input source | Where |
|---|---|
| `github("owner/repository", …)` | the git repository `https://github.com/owner/repository` |
| `git("https://…", …)` | a git repository on any host that serves the smart HTTP of git |
| `archive("https://…")` | an archive at an HTTPS address |
| `github_release("owner/repository", tag = …, file = …)` | a release file of GitHub |
| `declaration(blake3:…)` | one exact declaration, from any source of the substitution policy |

- **The first argument has no name**: the repository or the address. The others are named.
- **The reference.** `branch`, `tag`, `commit` or `newest_tag`, as [../infrastructure/host_pins.md](../infrastructure/host_pins.md) gives them, and at most one. With none, the input follows the default branch: the branch that `HEAD` of the host names. The pin records that branch (`branch = "main"`), so a review sees a change of the default branch as one line.
- **Why the default branch, against "exactly one reference" of the host tier.** That rule lets the reader see whether an input moves. With no reference the input moves, as with `branch`: one rule, which the glossary states. A rename of the default branch (`master` to `main`) needs no change of the file.
- **`newest_tag` never goes back.** `lexicons.update` refuses a tag whose version is lower than the version of the pin, so a host that hides the newest tag cannot move a lexicon back to an older release.
- **A signed input.** `signed_by = ed25519:<64 hexadecimal digits>` is the public key that must sign the commit or the tag: the key is in the file, beside the input. The resolver checks the signature of the git object (the SSH signature format of git, which `modustool ship` writes on each tag). The pin records the hash of the signed object (`signature = blake3:…`), and the fetch checks the signature again, so a hand edit of the pin that names an unsigned commit fails at the fetch. `ed25519:` is a literal, as `blake3:` is: a key in a text is a grammar in a text.
- **The bytes and the trust are two things.** The bytes come from any source, because a hash checks itself; the trust comes from the key that the file writes.

### The catalog of modus is an output of the lexicon of modus

`lexicon.lex` at the root of the repository of modus has the output `catalog`: `catalog = import("catalog.lex")`. A lexicon takes it as any input:

```
modus = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:…),
```

and reads `modus.catalog.c.module(here(), "tool.c")`. Nothing in the evaluator knows the catalog.

- **The release commit holds `catalog.lex`.** `modustool ship` builds the release boot image, writes `catalog.lex` from it ([application_projects.md](application_projects.md), "The catalog of the system"), and commits it with the changelog, before the signed tag. The build of the boot image does not read `catalog.lex`, so the file does not change the hashes that it lists. The release workflow builds the image again from the tag and stops the release when its catalog differs from the committed one; the reproducible check makes the two builds give the same bytes.
- **The object cache.** The release puts the module files, the tree of `catalog.lex` and the tree of the source of the tag on `cache.modus.systems:5010` by their hashes ([../infrastructure/cache_publication.md](../infrastructure/cache_publication.md)). An evaluation reads only the objects that it reaches (`lexicon.lex`, `pins.lex`, `catalog.lex` and the tree nodes above them), so another machine fetches those objects and not the whole source.
- **The release notes** give the tag, the commit, the tree hash of the source and `declaration(blake3:<tree hash of catalog.lex>)`. That declaration is the catalog record alone: a lexicon that needs no source of modus names it.
- **The release image holds the same objects**, so `lexicons.new` pins the release that the machine runs with no network.

### `lexicons.new`

`lexicons.new("tool")` writes `lexicon.lex` and `pins.lex` in a new store:

```
lexicon {
  source = here(),
  inputs = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:…),
  },
  outputs = {
    default = modus.catalog.c.module(here(), "main.c"),
  },
}
```

The input names its place and its key, and the pin names the release that the machine runs: its commit, its signature and the tree of its source, all from the release image.

### The value of a lexicon is its outputs

- **A lexicon file** is `lexicon { source, inputs, outputs, development }`.
- **Its value** is the record `outputs`: `recipes.build(tool.default)`, and an input reads `lexpkgs.zstd`.
- **Three fields of a lexicon reference are no outputs.** `x.inputs` gives the record of the input values of `x`, and is the place of an override. `x.source` gives its tree. `x.outputs` is refused with `Outputs_Read`, and the sentence gives `x.<output>`. An output named `inputs`, `source` or `outputs` is refused with `Output_Name_Reserved`.
- **`development` is read by `lexicons.enter` only.** It is no output, and `x.development` names an output of that name.
- **A `with` on the outputs** (`lexpkgs with { zstd = … }`) is the replacement of one field of the record. The other outputs do not read the new value: outputs have no self-binding. A change that other outputs must see is an input override.

### The names of a lexicon

| Name | Value |
|---|---|
| `inputs` | for each input, its value: the declaration of its pin, with its overrides |
| the name of each input (`modus`, `lexpkgs`) | `inputs.<name>` |
| the names of the evaluation (`lexicon`, `plan`, `declaration`, `github`, `git`, `archive`, `github_release`, `here`, `import`, `module`, `recipe`, `store`, `map`) | as in [declarations.md](declarations.md), "Lex: the console with eight forms of grammar and the names of the evaluation" |

- **The order of a lookup.** A `let` binding or a parameter hides a name, as today; then the names of the evaluation; then the input names.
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
- **The refusals.** A segment that the record does not have, at depth 1 (`inputs`) or at depth 2 (an input that the sub-lexicon does not have), is refused with `Field_Unknown`, the path, and the fields that the record has. A segment through a value that is no record is refused with `With_Kinds`. Nothing is forced past the refusal.
- **The value of an override** is an input source or a declaration value (an input of the parent, a field of one, a `with` on one). A function at any depth of that value is refused with `Function_In_Override`, unless a declaration reference holds it: the function `c.module` of a catalog is in a declaration that a hash names. A function of the parent has no hash, so the identity of the reference cannot hold it.
- **Nested overrides are nested paths.** `lexpkgs with { inputs.gt.inputs.modus = modus }` reaches an input of an input.
- **The order.** The overrides of a reference apply in order, and a parent adds its overrides after those of the sub-lexicon. The outermost override is the last, and it decides.

### The worked example

```
// kiln/lexicon.lex
lexicon {
  source = here(),
  inputs = {
    modus   = github("sachahjkl/modus", newest_tag = "v{version}", signed_by = ed25519:3b6a…),
    old     = declaration(blake3:9f2c…),        // the catalog of an older release, alone
    lexpkgs = github("sachahjkl/lexpkgs") with { inputs.modus = modus },
  },
  outputs = {
    default = lexpkgs.lua,
    zstd    = lexpkgs.zstd,
    probe   = modus.catalog.c.module(here(), "probe.c"),
    probe_on_old = old.c.module(here(), "probe.c"),
  },
  development = { modules = [lexpkgs.lua], stores = [store("kiln", .Read | .Write)] },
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

- **Two catalogs.** `kiln` builds `probe` with the catalog of the newest signed release of modus, and `probe_on_old` with the catalog of an older release, named by the hash in its release notes. `old` is a catalog record, not a lexicon, so `old.c.module` reads it with no `catalog`.
- **The override.** `kiln.zstd` forces `inputs.lexpkgs` of `kiln`: the reference (the tree of the pin of `lexpkgs`, override `inputs.modus = modus`). In it, `modus` of `lexpkgs` is the modus of `kiln`, not its own pin at `v0.116.0`. That pin is not read, and its tree is not fetched. `lua` and `zstd` get the builders of the catalog of `kiln`.
- **Two levels.** `gt` of `lexpkgs` has the override `inputs.modus = modus`, where `modus` is the input of `lexpkgs`: the modus of `kiln`. The modus of `kiln` reaches `gt` through the override that `lexpkgs` wrote, with nothing more in `kiln`.
- **The outermost decides.** If `kiln` also writes `inputs.gt.inputs.modus = other` on `lexpkgs`, the reference of `gt` holds two overrides of `inputs.modus`, that of `lexpkgs` then that of `kiln`: `other` decides.
- **No `outputs.`** `lexpkgs.lua` and `lexpkgs.zstd` read the outputs of the sub-lexicon directly.
- **The rights.** `.Read | .Write` is one set of the rights of a store ([flag_sets.md](flag_sets.md)).

### What is hashed

- **The identity of a declaration reference** is a BLAKE3 hash in the derive-key mode, with the context `modus declaration reference v1`, over its tree hash and the canonical encoding of its overrides in order. A declaration value in an override is encoded as its own identity. The chain of field names is not part of it.
- **One identity is one value.** An evaluation keeps one set of thunks for each identity, and the query cache keys its entries by it.
- **One sub-lexicon at two places is two values.** The same tree with two lists of overrides has two identities and two sets of outputs. The plan names the recipes of both.
- **The output of an evaluation writes an input as a declaration reference**: the tree hash and its overrides, never the forced record. A forced catalog holds a function, which no output holds: this is why `inputs = { modus = catalog }` was refused with `Unserializable_Value`.

### What `pins.lex` records

- **One pin for each input source that needs a resolve**: its provenance (`address`, `branch` when the default branch was followed, `commit`, `version` for `newest_tag`, `signature` for a signed input) and its `tree`.
- **No pin for `declaration(hash)`**: the hash is its own pin.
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

- **The `pins.lex` of a sub-lexicon** is an entry of its tree, so its tree hash covers it. The evaluation reads it for each input that no override replaces.
- **No derived hash.** The identity of a reference, the hash of a recipe and the tree of an output follow from the two files and the trees that they name.
- **One form of the pins.** The canonical pins form of [../infrastructure/host_pins.md](../infrastructure/host_pins.md), "The canonical pins form", with the fields above and the nested `inputs`; only the host tier writes `nix_archive_hash`. The one evaluator reads it, the service `lexicons` takes the pins as the typed output of the evaluation process, and its parser `pins_lex_parse` and the fields `source` and `ref` go. One writer, in a contract package that the tool and the service share. `modustool lex lint` gives no `empty_record` for a record that is the whole value of its file: `{}` is the pins of a lexicon with no input.

### The evaluation reads the trees that it reaches

The service that starts an evaluation gives it the objects of the pins that it can reach. An evaluation that reaches an object that its bundle does not hold stops with the record `Tree_Absent` and the hash. The service fetches the object, then evaluates again with the query cache of the first run. Each round adds one object at least, so the count of the objects that the graph reaches bounds the rounds. A tree that an override makes unreachable is never fetched.

### `here()` is the tree of its own declaration

`here()` gives the tree of the declaration whose text holds the call. One evaluation now holds several declarations, so one `here()` for the whole evaluation gives the tree of the parent to a sub-lexicon. So a function of a catalog that builds from a source takes that source as an argument: `modus.catalog.c.module(here(), "tool.c")`.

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

## Subtle points and hazards

- **`modus` and `inputs.modus` are one value.** The input name is a short way to read `inputs`.
- **A sub-lexicon tested alone and as an input gives two values** when its parent overrides it. Its own checks test the first one.
- **The first update of an input of modus resolves the whole source tree** to hash it. Later evaluations, here and on other machines, fetch only the objects that they reach.
- **A key that a publisher replaces** changes `signed_by` in each lexicon that names it: a review shows it as one line. The key of the tags of modus is in its release notes.
- **A later name of the evaluation refuses a lexicon with an input of that name.** Such a name comes with a release and its changelog fragment.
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

## The layers

Each layer adds one capability to a system that works:

1. The rename: `lexicon`, `lexicon.lex`, the service `lexicons`, and the glossary, in the code and in the guides.
2. The catalog of each release: `catalog.lex` in the release commit, its objects on the object cache, its hashes in the notes, its objects in the release image.
3. The evaluator: the binding of `inputs`, of the input names and of the pins of each declaration reference; the value of a lexicon as its outputs; `declaration(…)` through the pins; `here()` of each declaration; the output of an input as a declaration reference; `Tree_Absent`.
4. The source functions `github`, `git` and `archive` with `signed_by` and the default branch, `lexicons.update` that resolves them, `lexicons.new`, and the lexicons of `src/outside/projects` that read `modus`.
5. The overrides through declaration references, with their nested pins.
6. One form, one reader and one writer of `pins.lex`.

## State

Built: the dotted path on the right of `with` in the parser and in the evaluator, for records; the catalog declaration of each build (`build/catalog.lex`, `build/catalog_release.lex`); the canonical pins form and `modustool pins` of the host tier.

Left: each layer above. Today `declaration_eval` binds only `catalog`, to the `catalog.lex` of its bundle; `inputs` and `declaration(…)` through the pins are not wired; `inputs = { modus = catalog }` is refused with `Unserializable_Value`; `here()` is one tree for the whole evaluation; the catalog of a release is not published; `src/outside/projects/db_browser/project.lex` names `.read` and `.write`.

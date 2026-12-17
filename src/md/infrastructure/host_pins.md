# The host tier: Lex pins resolved on the host, fetched by Nix

The external sources of this repository are declared in `lexicon.lex` and pinned in `pins.lex`, the two files that `lexicons.update` reads and writes on modus. Until modus resolves and fetches over HTTPS ([../features/sources_over_https.md](../features/sources_over_https.md)), the host does those two steps: `modustool pins update` resolves a declared input on the host, and Nix fetches the pinned tree for the build.

The terms Pin, Declaration input, Source module and Catalog declaration are in [`docs/glossary/code.md`](../../../docs/glossary/code.md); Canonical pins form is in the same file.

## Purpose

A source of another lexicon (`lexpkgs`, and later the Odin fork and the C works of others) must enter the build at one exact state, with one command that moves it and one line of review that shows the move. A flake input does this for Nix only, in JSON, with a hash that modus does not use. A lexicon writes its inputs once, in Lex, and both the host build of today and the native `lexicons.update` of later read the same two files.

## Constraints

- The standalone Lex CLI uses its own pinned Formula compiler. Its source predates the array syntax required by the Modus compiler.
  Modus evaluates declarations with its embedded Lex evaluator. The host CLI does not select the compiler for Modus.

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": an input is named by the hash of its content.
- [../features/declarations.md](../features/declarations.md), "Declaration inputs and pins": `pins.lex` is a reviewable Lex text that the one parser reads; pins in a second text format are refused there.
- [../features/sources_over_https.md](../features/sources_over_https.md): the source functions of the catalog declaration, and the refusal of the archive that `codeload.github.com` makes of a commit.
- Nix evaluates a flake in pure mode: a fetch at evaluation needs a fixed commit and the Nix archive hash of its result.
- All automation is a command of the tool. A test never reaches the network.

## The chosen form

### What the repository declares

`lexicon.lex`, at the root:

```
lexicon {
  inputs = {
    lexpkgs = github("sachahjkl/lexpkgs", branch = "main"),
  },
}
```

`github` is a source function, a name of the evaluation ([../features/lexicon_inputs.md](../features/lexicon_inputs.md), "An input names where it comes from"). What changes: a call with no reference follows the default branch, which the host tier does not resolve yet.

`github` takes the repository and exactly one of four references:

| Argument | The input follows | Moves at `pins update` |
|---|---|---|
| `branch = "main"` | the newest commit of the branch | yes |
| `newest_tag = "v{version}"` | the tag with the highest version that matches the pattern | yes, when a newer tag comes |
| `tag = "v1.2.0"` | one tag | only when the host moves the tag |
| `commit = "<40 hexadecimal digits>"` | one commit | never |

- **A version pattern** holds `{version}` once, with literal text around it. `{version}` matches one or more groups of decimal digits joined by `.`, and versions compare group by group as numbers. A tag that does not match (a release candidate such as `v1.2-rc1`) is not a candidate. A pattern that no tag matches is refused with a sentence that names the pattern and the address.
- **One named argument for each kind of reference**, not one `reference` text. The reader of the declaration sees whether an input moves, and the resolver never has to guess whether a name is a branch or a tag. A call with two is refused by the evaluator, which names the two; a call with no reference is refused at `pins check`, with the name of the input. This replaces the argument `reference` that [../features/sources_over_https.md](../features/sources_over_https.md) had first.
- **An optional `path` argument** (`path = "library"`): names a relative folder inside the repository tree when the input is a subtree rather than the root. `path` must not start or end with `/`, contain `//`, or contain `..`.

### A short name for a host: a function of Lex

tack, a pinning tool for Nix, has shorturls: `github:owner/repo`, and aliases that the user defines (`mine = "gh:me/{path}"`). Here the source function is the short form of the host, and a `let` function is the alias that the user defines:

```
let
  mine = (name, branch) => github("sachahjkl/" + name, branch = branch),
in
lexicon { inputs = { lexpkgs = mine("lexpkgs", "main") } }
```

The evaluator checks the call: a wrong argument name is an `Argument_Unknown` error at its line, not a text that a resolver reads wrong later. The groups of tack (settings shared by several pins) are a `let` record and `with` in the same way.

### How the host reads `lexicon.lex`

The tool evaluates `lexicon.lex` with the one evaluator (`lex_evaluator.declaration_evaluate`), in mode `declaration`, with no binding, and forces only the field `inputs`. Each source function gives an input source, the record of its kind and of the arguments that the call gives (`{ kind = "github", repository, branch }`), and does nothing else. The record crosses into the tool as the canonical output of the evaluation, and the tool converts each field at one border: the text `kind` to the enum of the source kinds, the four references to the enum of the reference kinds.

- **Why the evaluator, not a reader of the syntax tree.** A `let` alias, a `with` and a function call are the forms that make a short name possible. Only the evaluator gives their value.
- **The kind is a text, not a member.** A member of an enum is not a value that the canonical output of an evaluation holds.
- The host tier resolves `github` only. An input of another kind (`git`, `archive`, `github_release`) is refused with the kind; an input that is no input source is refused, and `catalog` is no name of a declaration.

### The canonical pins form

`modustool pins update` writes `pins.lex` in one canonical form, the same bytes for the same pins. The service `lexicons` writes the same form for `lexicons.update`: one reader and one writer, in the contract package `modus:contract/lexicon_pins`, which the tool and the service share.

```
{
  lexpkgs = {
    address = "https://github.com/sachahjkl/lexpkgs",
    commit = "a2fced8cfaca4c44b980fabed8702575b2a9558e",
    nix_archive_hash = "sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=",
    tree = blake3:<64 hexadecimal digits>,
  },
}
```

- The pins in the byte order of their names; one pin for each block; one field for each line, in the byte order of the field names; two spaces of indentation; a comma after each field and each pin; one newline at the end. A lock with no pin is `{}` on one line, which `modustool lex lint` accepts: a record that is the whole value of its file gives no `empty_record`.
- No comment, no `let`, no expression: text literals and one hash literal only. A text holds no quote, no backslash, no `$` and no control character, so a literal is its bytes with no escape.
- The canonical form is a formatted form: `modustool lex fmt --check pins.lex` accepts it.
- **One reader, at one border.** The text is read only by the evaluator of Lex. Its canonical output crosses into `lexicon_pins.pins_read`, which gives typed pins or the first fault. A text that does not evaluate is refused with its line and its column; a pin of a wrong form is refused with the name of the pin and of the field, as the canonical output of a value holds no place. The service takes the evaluation of `pins.lex` from the evaluation process and keeps the pins in that output form, so it parses no text.
- **`pins check` refuses a `pins.lex` that is not byte for byte its canonical rewrite.** It reads the file with the one evaluator, writes the pins again in the canonical form, and compares the bytes. A hand edit that keeps the form passes the comparison and then fails on its hash at the fetch; a hand edit that changes the form fails here.

A Git pin requires `address`, `commit` and `tree`. It can also carry `nix_archive_hash`, `path`, `signature` and at most one of `branch`, `tag` and `version`. These fields distinguish a moving branch, an exact tag and a version selected by a pattern. A branch and a tag can have the same name. Neither replaces the commit. Archive pins carry no Git reference.

The fields in alphabetical byte order ([../features/lexicon_inputs.md](../features/lexicon_inputs.md), "What `pins.lex` records"):

- **`address`**: the place that the fetch reads, the HTTPS address of the git repository. On the host tier, a repository of GitHub only. The pin holds it so that a reader of `pins.lex` alone (the Nix reader) can fetch; `pins check` refuses an address that is not the one that `lexicon.lex` gives.
- **`branch`**: optional branch name when the input tracks a branch.
- **`commit`**: the commit that the reference named at the resolve, 40 lower case hexadecimal digits. Provenance, as in [../features/declarations.md](../features/declarations.md).
- **`inputs`**: nested pins for source overrides. The host checks their paths against the evaluated sources before it checks vendored trees. Each intermediate pin can serve several descendants.
- **`nix_archive_hash`**: optional SHA-256 of the Nix archive of the same tree, as Nix writes it (`sha256-` and 44 characters of base64). Present for inputs that Nix fetches at evaluation (`lexpkgs`); omitted for vendored inputs committed in `vendor/<name>` (`std`), which Nix reads directly from the repository tree.
- **`path`**: optional relative subfolder path inside the repository tree when the input pins a subtree (`path = "library"` for `std`).
- **`signature`**: optional BLAKE3 signature hash of a signed input.
- **`tag`**: optional literal tag name for an exact tag.
- **`tree`**: the BLAKE3 tree hash of the tree of the commit (or of its `path` subfolder), in the canonical tree format of modus (`modus:contract/tree_hash`). It is the identity of the input for modus: the value that the native fetcher and `vendor/<name>` verification check.
- **`version`**: optional matched version string for `newest_tag`.

**Why two hashes of one tree.** Nix and modus hash a tree in two formats, and neither can check the hash of the other. The tree hash is the identity, and the one that stays: when Nix no longer fetches, `nix_archive_hash` leaves the pin and `tree` does not change. Both come from one resolve, from one copy of the tree, so they name the same bytes.

### The resolve on the host: `modustool pins update [<input>]`

For each declared input, or for the one named:

1. **The commit.** `git ls-remote <address>`, with `GIT_TERMINAL_PROMPT=0` so that a repository that asks for a password fails and never waits, then the reference in its answer: `refs/heads/<branch>`; `refs/tags/<tag>`, or its peeled commit (`^{}`) for an annotated tag; each `refs/tags/` for a version pattern; for a fixed commit, the commit itself.
2. **The tree.** A tree that holds `.gitmodules` is refused: Nix fetches with no submodule, so the tree hash would name a tree that the repository does not hold; each submodule is one more input. `nix flake prefetch --json "git+<address>?rev=<commit>&shallow=1"` gives the folder of the store and its Nix archive hash. It is the fetcher that the Nix reader calls with the same arguments, so the hash is the one that the build checks.
3. **The tree hash.** The tool hashes that folder as a modus tree: each file an object by its BLAKE3 hash, each folder a tree, a folder past the entries of one node cut into nodes of parts by `tree_hash.cut_entry_add`, the cut that the storage service runs at a freeze: one implementation of one format. A symbolic link is refused with a sentence that names its path: the tree format has no link. The executable bit is not in the format and is not kept.
4. **The write.** The tool writes the new `pins.lex` in the canonical form, the other pins as they were, and prints each field that moved, as `<input>.<field>: <before> -> <after>`. A pin of an input that `lexicon.lex` declares no more is removed, and the tool prints it; a declared input left with no pin gets a line too. The tool writes `pins.lex.new`, then renames it: an interrupted write never leaves half a file.

An existing `pins.lex` that does not read stops the update with its fault: it is not written over. `modustool pins update` reaches the network; no check runs it.

### `modustool pins check`

With no network: `lexicon.lex` evaluates and each input names one reference of a valid form; `pins.lex` evaluates, each field has its form, and the file is canonical; each declared input has a pin and each pin a declared input; each address (and optional `path`) is the declared one; the pin of an input declared with `commit` holds that commit; for every pin whose `vendor/<name>` folder exists (and every vendored pin without `nix_archive_hash`), the `MODTREEC` v3 tree hash of `vendor/<name>` matches `pin.tree`. `modustool check static` runs it.

### How Nix reads `pins.lex`

The host tier accepts only GitHub git pins. Every reference needs a commit, even a branch or tag. An archive at the same address supplies no commit for Nix to fetch.

`tools/modustool/pins/pins_reader.nix` reads `pins.lex` line by line with `builtins.split` and `builtins.match`. It accepts only the canonical pins form: it checks every line, the required fields (`address`, `commit`, `tree`), the optional canonical fields (`branch`, `nix_archive_hash`, `path`, `signature`, `version`), the exact alphabetical byte order of fields within each pin, and the alphabetical byte order of pin names before it gives any pin, and throws on any unknown field, duplicate field, wrong order, missing required field, or other line with its number and the form that it expected. `{}` on one line gives no pin. An address is a repository of GitHub only, the set that the tool keeps. For each pin with `nix_archive_hash`, it calls the fetch that it takes as its argument, by default `builtins.fetchTree { type = "git"; url = address; rev = commit; narHash = nix_archive_hash; shallow = true; }`, and adds `modusTree`, the tree hash. For a vendored pin with no `nix_archive_hash` (such as `std`), it does not call `fetch` and returns `{ address, commit, modusTree }` (plus `path` when present). `flake.nix` gives the result as `lexpkgsSource`, the tree of the input `lexpkgs`.

- **Why the reader beside the writer.** The format and its readers change together; the folder of the package of the tool holds them.
- **Why `fetchTree` and not `fetchGit`.** `fetchGit` applies `export-ignore` since Nix 2.20, so its tree is not the tree of the commit; `nix flake prefetch`, which gives the hash, fetches as `fetchTree` does.
- **What proves it.** Each reader is checked on its own side. `pins check` proves that the evaluator reads `pins.lex` and that the file is canonical. The check `pins-reader` of the flake (`pins_reader_check.nix`) runs the Nix reader with a stub fetch and no network: on the `pins.lex` of the repository, on a file of two pins whose names and commits it knows, and on each form that it must refuse (line ends of CR, no final newline, two fields swapped, names out of order, a name twice, an address that is not GitHub, a commit of 39 digits, a lock with no pin on two lines or with no final newline). No test reads one file with both readers and compares them.

### Which inputs move

- **The sources that the system takes move to `lexicon.lex`**: `lexpkgs` first; the Odin fork, the C works of `src/outside` and the fonts later, one at a time, as `ROADMAP.md` says. These are the inputs that `lexicons.update` resolves on modus later.
- **`nixpkgs` and `git-hooks` stay flake inputs.** They are not inputs of the system: they are the host that builds it, read before any code of this repository runs (`nix develop`, `nix flake check`). A flake input is a flake with its own outputs and its own inputs to follow; to read one from `pins.lex` needs a resolver of flakes in Nix, the large part of tack, for no input of modus.

## Refused forms

- **Pins in JSON (`pins.json`), generated from `pins.lex` or in its place.** A second format for one concept, with a check that the two agree. [../features/declarations.md](../features/declarations.md) refuses pins in a second format.
- **A general parser of Lex written in Nix.** Too large: the grammar of Lex, its literals and its escapes, in a second implementation that must agree with the one parser.
- **A free line format that is not Lex** (`name commit hash`). modus would then read two formats for one concept.
- **The flake inputs as the pins.** `flake.lock` holds the Nix archive hash only, which modus does not use, and Nix alone writes it.
- **Shorturls in a text** (`"github:owner/repo"`). A small grammar inside a text, read by each resolver; a fault in it is found at the resolve, not at the evaluation. A function of the catalog and a `let` function do the same work, and the evaluator checks them.
- **One `reference` text for a branch, a tag or a commit.** The reader of the declaration does not see whether the input moves, and a name that is both a branch and a tag needs a refusal of its own.
- **The archive of GitHub (`type = "github"` of Nix).** Its content is not the tree of the commit ([../features/sources_over_https.md](../features/sources_over_https.md), "The resolve of each source").
- **A comment in `pins.lex`.** Each reader must then skip it, and the canonical rewrite drops it.
- **A copy of tack in the repository.** tack resolves flakes and TOML; its resolver in Nix is more than 1000 lines, for parts (patches, nested flakes, overrides by a consumer) that no input of modus needs.

## Subtle points and hazards

- **The tree hash comes from the copy of Nix in the store.** The folder that `nix flake prefetch` writes is the tree of the commit with no `.git` and no `export-ignore` applied; a tree with submodules is refused. The native fetcher must write the same tree; a difference shows as another tree hash for one commit.
- **The order of the names in a tree** is the byte order of UTF-8, the order of `tree_hash`, which is not the order of a listing of the host.
- **A tag that the host moves** changes the commit at the next `pins update`; the line of `commit` shows it in the review.
- **The contract keeps its own list of the words of Lex.** A contract package imports no support package, so `lexicon_pins` cannot ask the parser whether a name is a word of Lex. A host test of the tool compares the two lists.
- **A form refusal has no line.** The canonical output of an evaluation holds values, not places. A refusal of the evaluation names its line and its column; a pin of a wrong form names the pin and the field, which find the line in a canonical file.
- **`lexpkgs` has its own `pins.lex`** with other fields (the metadata of its packages). It is not in the canonical pins form, and the host tier never reads it.
- **The first evaluation of `lexpkgsSource`** fetches from GitHub; later ones read the store.

## State

Built: `lexicon.lex` and `pins.lex` at the root with the input `lexpkgs`; the contract package `lexicon_pins` (the typed pins, the one reader of the evaluation of `pins.lex`, the writers of the canonical text and of the canonical output), which the tool and the service `lexicons` share; the package `tools/modustool/pins` (the read of both files through the evaluator, the rules of the host tier, the tree hash of a folder, `pins update` and `pins check`); `pins check` in `modustool check static`; the Nix reader and its check `pins-reader`, and `lexpkgsSource` in `flake.nix`; the cut of a large folder in `tree_hash`, which the freeze of the storage service and the tool share.

Left: `lexicons.update` on modus moves the tree of a pin and keeps its commit, until the resolve of the source functions writes both; the sources of `flake.nix` that move to `lexicon.lex` (the Odin fork, the C works of `src/outside`, the fonts), the other source kinds when an input needs them, and the native tier of [../features/sources_over_https.md](../features/sources_over_https.md), which reads the same two files.

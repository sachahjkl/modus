# Vendored inputs of a project

Status: **All six steps landed on 2026-12-11.** This design replaces "The sources that a project does not own" of [modules.md](modules.md), `--pins` and `formula pins`.

## Purpose

A project names each source that it does not own, keeps an exact copy of it, and moves it with one command. A build reads the copy and never the network. A project that names nothing builds as before, with the library that its compiler installed.

## Prior art

- **Jai** searches a local folder of modules before the modules of the compiler: the order of resolution below.
- **Go** commits the copy (`vendor/`) and builds with no network: the copy and the offline build.
- **Cargo and Zig** keep a lock with a content hash for each dependency and rewrite it with one command: `pins.lex` and `formula vendor update`.
- **Refused**: the registry and the solver of versions of npm and Cargo ([modules.md](modules.md), "Refused forms"), and the nested copies of `node_modules`.

## The layout of a project

Git records whether a regular file is executable. Nix includes that bit in the archive hash, but MODTREEC v3 hashes only paths and contents. Extract executable files with mode `0755` on Linux. Ignore special permission bits and archive ownership.

```
project/
  lexicon.lex      what the project takes, and from where
  pins.lex         the commit and the tree hash of each input
  vendor/
    raylib/        the tree of the input `raylib` at its pin
  build.fm
  src/
```

- **The root of a project is the nearest folder above the root source module that holds `lexicon.lex`**, as `go.mod` and `Cargo.toml` mark a project. A compile with no such folder has no project and no inputs: it builds as before.
- **The folder is `vendor/`, not `modules/`.** In formula a module is the binary, and its source is a source module ([modules.md](modules.md), "The terms"). `vendor/` is the word of Go, Cargo and PHP for a committed copy.
- **The project commits `vendor/`.** A clone builds with no network, and a review sees each changed line of an input. A project that does not commit it runs `formula vendor sync` after a clone.

## Project templates

`formula init mon_app` creates a minimal program. Explicit `--template minimal` selects the same
offline template. `--template ui` adds a small interactive form built entirely from the
[standard widgets](ui.md) and their native window host. It shares the minimal template's
empty manifests. Both work from the compiler distribution without a package fetch.
`--template trame` adds a pinned Trame release through the same operation as
`formula vendor add trame github:sachahjkl/trame@<version>`. All templates write `src/main.fm`,
`lexicon.lex` and `pins.lex`. Stage the new project beside its destination and refuse to replace
existing files. Adding Trame to an existing project never creates or replaces its entry point.

With `--source <checkout>`, take the local Git HEAD through `vendor_add_local`. The project records
the upstream and commit, never the machine's directory. This is also the release test for a Trame
candidate before the public tag exists.

The Trame release owns `templates/formula/main.fm`. Copy its bytes without evaluating a generator.
It declares `#module main`, imports `trame:platform` and displays a pixel buffer. It needs no Nix,
Rust, native Trame archive or image decoder. The application owns its event loop. With `--smoke`
it must present a frame and exit, reporting failure if opening the window or presenting fails.

The dependency root can supply `collections.lex`, a data record:

```lex
{ root = "src", collections = { vendor = "vendor" } }
```

Resolve the consumer's input name to `root` inside the verified tree. Resolve the other collections
only for imports originating in that tree. Two packages can thus use `vendor:` without exposing
private imports to each other or the caller. Reject absolute paths, escapes and missing directories.
Without a descriptor the input folder itself is the root. Keep the whole tree under its original
pin: fetching only `src` loses both the template and the sibling `vendor` folder. This rule belongs
to the loader, so `check`, `build`, `run` and the editor agree even without `init`.

The release test starts in an empty folder. Run `formula init mon_app --template trame`, then
`formula run mon_app/src main -- --smoke` with a virtual display and no network. Repeat with an
existing project and `vendor add`. A successful build alone misses unresolved Linux imports:
in 0.20.0 the static ELF reaches the trap in `emit_foreign_stub` on `getenv` in
`platform.choose_backend`. System imports must resolve for both `build` and `run`; an unresolved
import must fail at build time. Keep programs without system imports independent of a system linker.

## The files

Both files are Lex records: the data form of the language of modus, which formula already reads for `pins.lex`. A project of formula is then a lexicon of modus too.

### `lexicon.lex`: what the project takes

Written by hand or by `formula vendor add`.

```
lexicon {
  inputs = {
    std = github("sachahjkl/formula", path = "library", tag = "v0.17.0"),
    raylib = github("someone/raylib-fm", branch = "main"),
    noise = archive("https://example.org/noise-1.2.tar.gz"),
  },
}
```

- **An input source** is `github("owner/repository", …)`, `git("https://…", …)` or `archive("https://…")`, the source functions of modus (`lexicon_inputs.md` of modus). `path` names a folder of the tree: the input is that folder.
- **The reference** is one of `branch`, `tag`, `commit` or `newest_tag`, at most one. With none, the input follows the default branch, as in modus.
- **The name of an input is the name of its collection**: `#import "raylib:shapes"`.

### `pins.lex`: the lock

Written by `formula vendor` only, in canonical form.

```
{
  raylib = {
    address = "https://github.com/someone/raylib-fm",
    branch = "main",
    commit = "7d2e0b1c4f…",
    tree = blake3:ab12…,
  },
}
```

- **The fields of a pin of modus**, as today: `address`, `commit`, `tree`, and the optional `branch`, `nix_archive_hash`, `signature` and `version`. New: `path`, the folder of the tree that the input is. Unknown fields, duplicate names, malformed literals and zero hashes are refused at their line and column.
- **`tree` is the `MODTREEC` v3 hash of the copy** (`blake3.derive_key("modus tree v2", …)` over UTF-8-sorted entries of `Object = 1`, `Tree = 2` and `Part = 3` nodes, cut at 4096 entries and 64 parts), the hash of modus. A copy and a lexicon input of modus at the same commit have one hash. A symbolic link or a non-regular entry is refused with its path; permissions and times are not hashed.
- **Canonical form**: names sorted, two spaces of indentation, one field on each line, a comma after each field. A moved input is then one or two changed lines, the rule of modus.

### The grammar that the reader takes

A value is a record `{ name = value, … }`, a list `[value, …]`, a string, an integer, a boolean, a hash literal `blake3:<64 hex>`, or a call `name.name(value, …, name = value, …)`. A `lexicon.lex` of modus can hold more (`with`, functions); the reader of formula refuses each other form with its place and the name of the form, so a project never reads a file in two ways.

## The resolution of a collection

`#import "raylib:shapes"` takes the first of:

1. `--collection raylib=<folder>`: a local override, to work on an input in place.
2. `vendor/raylib`, when `pins.lex` of the project pins `raylib`.
3. `#collection raylib "<folder>"` in the root source module, as today.
4. For `std` only: the library of the compiler, as today.

`base:` is always the compiler's: it is a part of the compiler.

- **A build never reads the network and never hashes `vendor/`.** `formula vendor check` hashes the copies; the cache of modules checks the tree hashes again before a warm hit ([modules.md](modules.md), "The cache of modules").
- **The warnings follow ownership**: an input in `vendor/` is code that the project does not own, so it gives no warning ([diagnostics.md](diagnostics.md), "Warnings"). Checking its folder as a root shows them.

## `std` as an input

With no input `std`, `std:` is the library that the compiler installed. With one, `std:` is `vendor/std`: the library that the project was tested with.

- **The compatibility is code, not a list of versions.** `base:runtime` exports `BASE_CONTRACT`, a number that changes when the contract of `base:` changes (an intrinsic, the context, the runtime). The library holds `base_contract.fm`, which asserts the number that it was written against. A mismatch is one error that names both numbers and both ways out: `formula vendor update std`, or `formula upgrade`.
- **Why**: a project, and modus, build with the library that they tested, and learn at once when the compiler moves under them, instead of building with another library in silence.

## The inputs of an input

Modus computes its catalog in a Lex `let` expression. Its final `lexicon` declares literal inputs.
Only the read-only transitive check can project this record. It balances the bindings, subjects and
outputs without executing them. It parses the complete inputs with the data reader. A computed input,
duplicate field, malformed delimiter or trailing expression fails the check. Never write a projection
back to an input: doing so loses its catalog. The project's own manifest and all pins remain data.

**One copy for each name, which the project chooses.** The names of the inputs are one flat set, as a parent of modus decides for its sub-lexicons. No solver.

- **A missing input**: when `vendor/raylib/lexicon.lex` takes `json` and the project names none, `formula vendor check` fails with the command that adds it, from the source in the lexicon of `raylib`.
- **Another commit**: when the project pins `json` at another commit than `raylib` does, `check` gives a note. The project's pin wins.
- **One name, two sources** (another address or another path): an error, with both sources. Giving an input of an input another name is Later.

## The command line

| Command | Network | What it does |
|---|---|---|
| `formula vendor add <name> <source>` | yes | Writes the input into `lexicon.lex`, resolves its reference, copies its tree into `vendor/<name>`, writes its pin. `<source>` is `github:owner/repository[/path][@reference]`, `git:<https address>[@reference]` or an `https` address of an archive. |
| `formula vendor update [name…]` | yes | Moves each input, or each named one, to the newest commit of its reference; rewrites `vendor/` and `pins.lex`; prints one line for each input that moved: `raylib  main  3a9f1c2 → 7d2e0b1  12 files, +340 −95`. |
| `formula vendor sync` | yes | Makes `vendor/` equal to `pins.lex`. It never moves a pin. |
| `formula vendor check` | no | Each copy has the hash of its pin, each collection that a source imports has a pin or another resolution, each input of an input is there. CI and the hook before a commit run it. |
| `formula vendor list` | no | A table: name, source, reference, commit, version, state. |
| `formula vendor remove <name>` | no | Removes the input from `lexicon.lex`, its pin and its folder. |
| `formula vendor hash <folder>` | no | Prints the tree hash of a folder. |

- **The commands are procedures** with typed records ([command_line.md](command_line.md)): a build program and modus call them with no command line.
- **A message names its subject** ([diagnostics.md](diagnostics.md), "The form"): `` `raylib` has no pin in pins.lex: run `formula vendor add raylib <source>` ``, `` the copy `vendor/raylib` is not its pin: its tree is blake3:ab…, the pin says blake3:cd…: run `formula vendor sync` ``.
- **The fetch**: `std:net/git` reads the references of a repository over the smart HTTP of git (`info/refs`, packet lines) to turn a branch or a tag into a commit, with no clone. The tree comes as an archive (`/archive/<commit>.tar.gz` on GitHub), unpacked, then hashed: a tree that is not the hash that the pin records is refused. An update records the new hash that it computed.

## The modules of the library

An offline generator uses `vendor_add_local` with the GitHub repository name, a checkout and a full commit ID. Git reads the commit, not the index or the working files. The checkout can be a linked worktree. Disable lazy object fetches: a missing object is an error. Give the archive a wrapper directory so a tree with one folder keeps that folder. The local and downloaded archives share extraction, hashing and manifest updates. Only the GitHub source and revision belong in the project.

| Module | What |
|---|---|
| `std:encoding/lex` | New. The one reader of Lex data and its canonical writer. The compiler, `formula vendor`, the tools of modus and build programs use it. It replaces the parser of pins of the compiler (`src/checker/pins.fm`). |
| `std:hash/tree` | Moved out of the compiler: the `MODTREEC` v3 tree hash. |
| `std:net/git` | New: the references of a repository over smart HTTP. No clone, no pack. |
| `std:vendor` | New: the commands of `formula vendor` as procedures. |

They use `std:net/http` (with TLS), `std:archive/tar`, `std:compress/gzip` and `std:hash/blake3`.

## What goes

- `--pins`, `formula pins hash`, `formula pins check`, `workspace_set_pins`, and the parser of `src/checker/pins.fm`.
- `discover_build_fm_collections` (`src/commands/build.fm`): it parsed `build.fm` to guess the collections of a project. The root of the project and `pins.lex` give them.

## Refused forms

- **A folder named `modules/`.** It names source with the word of the binary.
- **A registry and a solver of versions.** The build then depends on the network and on the state of a registry ([modules.md](modules.md)).
- **Nested copies, an input inside the copy of another.** Two copies of one name build two libraries in one program, and their types differ.
- **A second file for the inputs** (a `formula.toml`, a `deps.lex`). `lexicon.lex` and `pins.lex` are the files of modus: two descriptions of one concept drift apart.
- **JSON or TOML.** Lex records are the data form that formula and modus already read and write, with one reader.
- **Hashing `vendor/` at each build.** It costs a read of each file of each input at each build; the check is a command, which CI and the hook run.
- **A clone of git to fetch.** A clone needs the pack protocol and its deltas; a reference and an archive need two HTTPS requests.

## Steps

Each step is one landing, with its tests and the full suite.

1. `std:encoding/lex` and `std:hash/tree`; the compiler reads `pins.lex` through them, and `src/checker/pins.fm` goes. Done on 2026-12-11 (`library/encoding/lex/lex.fm`, `library/hash/tree/tree.fm`, `library/vendor/pins.fm`).
2. The root of a project, the resolution of collections through `vendor/`; `--pins`, `workspace_set_pins` and `discover_build_fm_collections` go. Done on 2026-12-11 (`library/vendor/project.fm`, `src/checker/loader.fm`, `src/checker/warnings.fm`).
3. `formula vendor check`, `list`, `hash` and `remove`; `formula pins` goes; the hook runs `check`. Done on 2026-12-11 (`library/vendor/commands.fm`, `src/commands/vendor.fm`).
4. `std:net/git`, `formula vendor add`, `update` and `sync`. Done on 2026-12-11 (`library/net/git/git.fm`, `library/vendor/fetch/fetch.fm`, `src/commands/vendor.fm`).
5. `std` as an input, with `BASE_CONTRACT` and `base_contract.fm`. Done on 2026-12-11 (`library/base_contract.fm`, `base:runtime.BASE_CONTRACT`, `src/checker/loader.fm`).
6. Modus vendors `std` and uses `std:binary/modus` to write modules. Done in Modus commit `90c1a4937`.

## The test that breaks this design

A project with `std` and `raylib` as inputs builds with no network after a clone; one changed byte in `vendor/raylib` makes `formula vendor check` fail with the path and both hashes; `formula vendor update raylib` moves one pin and changes one or two lines of `pins.lex`; a compiler with another `BASE_CONTRACT` refuses `vendor/std` with one error.

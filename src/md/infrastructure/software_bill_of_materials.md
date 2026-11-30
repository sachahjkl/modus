# The software bill of materials

`modustool sbom [--output <file>] [--timestamp <time>]` writes the dependencies of modus as a CycloneDX 1.6 document in JSON. The terms Software bill of materials and Build input are in [`docs/glossary/project.md`](../../../docs/glossary/project.md).

## Purpose

A scanner (OSV-Scanner, Dependency-Track, the dependency submission of GitHub) reads a CycloneDX document and reports the known faults of each component, and each license. The command gives it every work that modus builds with, tests with, or holds a copy of, each with its version, its address, its hashes and its license, from the files that already pin them.

## Constraints

- Each fact has one record. The document is computed from the records, never kept in the repository (`docs/PROPERTIES.md`, "11. Reproducible system": the same records give the same bytes).
- [credits_and_licences.md](credits_and_licences.md): `docs/CREDITS.md` is the one checked document of the works of others and of their licenses.
- [../features/declarations.md](../features/declarations.md): `pins.lex` is the one lock of the declared inputs, read by the one evaluator.
- A component with no license or no hash is a fault of a record: the command refuses it and names it. It never writes a component with a hole.
- The tool runs in the development shell or in a check of the flake; it does not evaluate Nix itself.

## The chosen form

### The records

| Components | Record | Version | Address and hashes | License |
|---|---|---|---|---|
| The inputs of the flake: `nixpkgs`, `git-hooks`, and each input that they lock | `flake.lock`, each node but `root` | `rev` | `url` or `owner` and `repo`; `narHash` | The row of the input in `docs/CREDITS.md`, section Build inputs |
| The sources that the flake fetches (Odin, chibicc, doomgeneric, the patch of LLVM, the fonts of Paper Mono and B612, stage0-posix, GNU Mes, NYACC, TinyCC, SQLite, Lua, zstd) and the packages of Nixpkgs that the build and the tests use (LLVM, QEMU, OVMF, NASM, swtpm, OpenSSL, the kernel and busybox of the guest, Spleen, the Noto fonts, ...) | `MODUS_SBOM_COMPONENTS`: a JSON file that `flake.nix` writes at evaluation from the fetches and the packages themselves | The version of the package, or of the fetch | The address and the fixed-output hash of the fetch | The SPDX identifier of the package in Nixpkgs (`meta.license.spdxId`); for a fetch, the row of the source in Build inputs |
| The copies that the repository holds | `docs/CREDITS.md`, section Reused code: each row whose place is a path of the repository | none | The bytes of the place | The License cell of the row |
| The pins of the declared inputs | `pins.lex` at the root, when it exists, evaluated by `lex_cli` with the one evaluator | `commit` | `address`; `nix_archive_hash`; `tree` as BLAKE3 | The row of the pin in Build inputs |

- **Nix writes the list of the flake.** The address, the commit and the hash of each fetch are written once, in the call of the fetch. `flake.nix` reads them back from the fetch (`src.urls`, `src.rev`, `src.outputHash`) and from the package (`version`, `meta.license`), and writes the list with `builtins.toJSON`. A Nix hash becomes hexadecimal with `builtins.convertHash`. A `mirror://` address becomes its first mirror. These are strings of the evaluation: writing the file builds no package.
- **A license comes from one record.** For a package of Nixpkgs, its `meta`; for every other component, a row of Build inputs whose Input is the name of the component. A row for a component whose `meta` names a license is refused (two records of one fact), and so is a row that names no component (a record of nothing).
- **A row of Reused code whose place is an import path** (`base:runtime`, `core:reflect`) is a part of the component `odin`, the compiler that holds it: it adds no component.
- **The hash of a place of the repository.** A file: the SHA-256 and the BLAKE3 of its bytes. A folder: the same two hashes of its listing, the concatenation, for each file under it in the byte order of its path from the folder, of the path, a byte 0, the size in decimal, a byte 0, and the bytes of the file.

### The document

- **The root component** is `modus`, with `RELEASE_NUMBER` of `src/library/modus/contract/release/release.odin`, the purl `pkg:github/sachahjkl/modus@<release number>`, and the license of `LICENSE`. It depends on each component that it reads directly: the inputs of `root` in `flake.lock`, each component of the flake list, each copy and each pin.
- **The reference** (`bom-ref`) is the kind of the record and the name: `flake:<input>`, `source:<name>` for a fetch of `flake.nix`, `package:<name>` for a package of Nixpkgs, `copy:<place>`, `pin:<name>`. The list of the flake gives the kind of each entry (`origin`), so that a fetched source and a package of one name (the source of zstd for its module, the package zstd for the release image) stay two components.
- **The purl.** A source on GitHub: `pkg:github/<owner>/<repository>@<commit>`. Every other address: `pkg:generic/<name>@<version>?download_url=<address>`, the address percent-encoded. A copy: `pkg:generic/<the Upstream cell as a slug>?checksum=sha256:<hex>`, because a copy has no version of its own. The name of a copy is its place.
- **The hashes.** `SHA-256` for every component, `BLAKE3` for a copy and a pin. The property `modus:sha256_of` says what the SHA-256 covers: `file`, the bytes at the address; `nix_output`, the output of the fetch as Nix checks it (the Nix archive of a tree, a patch after its normalization); `listing`, the listing of a folder. The property `modus:blake3_of` says the same for BLAKE3: `file`, `listing`, or `tree`, the tree hash of modus.
- **The license** is `{"expression": "<SPDX expression>"}`, the form of CycloneDX for any SPDX expression, `NONE` included.
- **The dependencies.** `dependsOn` of each node of `flake.lock` follows its `inputs` (a `follows` path is resolved from `root`); a component of the flake list names its own; the others have none.
- **The order.** The components by `bom-ref`, the fields of an object in one fixed order, the properties and `dependsOn` sorted. The document has no time, unless `--timestamp` gives one (`YYYY-MM-DDTHH:MM:SSZ`).
- **The serial number.** `urn:uuid:` and the UUID of version 8 (RFC 9562, "custom") made of the first 16 bytes of the BLAKE3 hash of the document written with no serial number, with the bits of the version and of the variant set. The same records give the same number; another record gives another one.
- **`--format cyclonedx`** is the one format, and the default. A second format is a new member of the closed set `Sbom_Format`.

### The check

`modustool check static` writes the document to `build/sbom.cdx.json`. It fails on each refusal of the command, and on a component with no purl, no license or no hash. The host tests of the package `sbom` check the edges on records of the test: an empty list, a license missing, a hash missing, two components with one name, a row of Build inputs that names no component, an unknown `type` of `flake.lock`, two runs that give the same bytes, and a document that `core:encoding/json` reads back.

## Refused forms

- **The document kept in the repository.** A second record of every pin, late after each update of `flake.lock` or `pins.lex`.
- **The tool reads `flake.nix` as text.** The page of the licenses does it for a few patterns, and each new form of a fetch then breaks it in silence. Nix knows each fetch: it writes the list.
- **The tool runs `nix eval`.** It would copy the tree to the store at each run, and the check of the flake cannot call Nix.
- **The licenses written in `flake.nix`.** `docs/CREDITS.md` is the checked document of the licenses; a second place would drift from it.
- **A component per package of the closure of Nix** (glibc, bash, every library of QEMU). The closure is the business of Nix, and a scanner of Nix reads it; this document lists what modus chose and pinned.
- **SPDX as a second format now.** No reader of this repository asks for it; `Sbom_Format` holds its place.

## Subtle points

- The `narHash` of a node of `flake.lock` and a `nix_output` hash are not the hash of the archive at the address: a scanner that compares the bytes of the download with them fails. The property says so.
- The license of a lexicon will come from its `license` field ([../features/lexicon_metadata.md](../features/lexicon_metadata.md), layer 3): `modustool sbom` then reads the metadata of a lexicon there, and a pin of a lexicon needs no row of Build inputs.
- The pins enter the document only when `pins.lex` exists: the pins of the host tier bring the input `lexpkgs`. Until then the document has no pin, and that is the truth.
- The list of the flake is in the environment of the development shell and of the check `static` only. Another shell has no `MODUS_SBOM_COMPONENTS`, and the command refuses with the sentence that names the variable.

# Lexicon metadata: what a lexicon and each output say about themselves, and the search over them

A lexicon says what it gives, under which license, and where to read more, in known fields of its record. Each output says what it is with `described(value, { … })`. The service `lexicons`, the console completion, the manual, the bill of materials and the search read these fields from that one place. A module description carries the fields that apply to a module ([module_descriptions.md](module_descriptions.md)).

The terms Lexicon metadata, About sentence, Output description, Subject, Keyword and Source provenance are in [`docs/glossary/code.md`](../../../docs/glossary/code.md). The record of a lexicon and its reader are in [declarations.md](declarations.md), "Lexicons", and [lexicon_inputs.md](lexicon_inputs.md).

## Purpose

- **A user knows what an input gives before using it.** `lexicons.inputs` and the console completion show one sentence for each lexicon and each output.
- **A user finds a program without knowing its name.** `lexicons.search(lexpkgs, "image")` lists the outputs whose name, subjects, keywords or about sentence match.
- **One place for each fact.** The license of a lexicon is written once, and the bill of materials, the site and `lexpkgs` read it there. A fact that another part of the system already holds (the version, the repository, the authors, the platform) is not written again.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": a description changes no recipe hash, so a correction of a sentence rebuilds nothing.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "19. A command is a function: no text between processes": each field is a typed value at the border of the reader; a text field is shown, never parsed by a process.
- [lexicon_inputs.md](lexicon_inputs.md), "The value of a lexicon is its outputs": an output keeps its plain value, `lexpkgs.zstd`.
- [declarations.md](declarations.md), "The evaluation budget": the search evaluates descriptions inside the one budget, and forces no recipe.
- The rule of the descriptions of the project: a description says what the work does for its user, and names no platform, operating system or language.

## The standards compared

Each row is a field of an established standard. "Kept" takes the field with the name of modus, "merged" joins it to another field of modus, "computed" takes it from a fact that the system holds already, and "refused" gives the reason. The standards: Cargo `[package]`, npm `package.json`, nixpkgs `meta`, PyPI classifiers, Debian control, AppStream metainfo, the OCI image annotations (`org.opencontainers.image.*`) and the CycloneDX component.

| Standard fields | Decision | modus field | Where |
|---|---|---|---|
| Cargo `description`, npm `description`, nixpkgs `description`, AppStream `summary`, Debian short description, OCI `description`, CycloneDX `description` | kept | `about` | lexicon, output, module |
| nixpkgs `longDescription`, AppStream `description`, Debian long description, Cargo `readme` and `documentation`, OCI `documentation`, AppStream `url help` | merged: one path to a document in the tree, which holds the long text and the guide | `documentation` | lexicon, output |
| Cargo `license` and `license-file`, npm `license`, nixpkgs `license`, OCI `licenses`, CycloneDX `licenses`, PyPI `License ::` | kept: an SPDX expression; a license outside the SPDX list is `LicenseRef-<name>` with its text in the tree | `license` | lexicon, output |
| AppStream `metadata_license` | refused: the file of the lexicon is under the license of the lexicon | none | none |
| Cargo `homepage`, npm `homepage`, nixpkgs `homepage`, AppStream `url homepage`, OCI `url` | kept | `home` | lexicon, output |
| Cargo `repository`, npm `repository`, AppStream `url vcs-browser`, Debian `Vcs-*`, OCI `source`, nixpkgs `downloadPage` | computed: the input source that a parent writes names the repository, and the pin names the commit | none | the input |
| nixpkgs `changelog`, AppStream `releases`, CycloneDX `releaseNotes` | kept: a path to the changelog in the tree | `changelog` | lexicon |
| npm `bugs`, AppStream `url bugtracker` | kept | `issues` | lexicon |
| CycloneDX external reference `security-contact`, `security.txt` | kept: the address to report a vulnerability, which a public issue page is not | `security_contact` | lexicon |
| npm `funding`, AppStream `url donation` | kept, as the reuse list gives a funding link for each work | `funding` | lexicon |
| AppStream `icon`, the folder `branding/` of `lexpkgs` | kept: a path to a picture in the tree | `mark` | lexicon, output |
| AppStream `screenshots` | kept: paths in the tree, each with a caption | `screenshots` | lexicon, output |
| Cargo `keywords`, npm `keywords`, AppStream `keywords` | kept: free words of a checked form | `keywords` | lexicon, output, module |
| Cargo `categories`, AppStream `categories`, PyPI `Topic ::`, Debian `Section` | kept: members of the closed set `Subject`, which the module file holds as a set of bits | `subjects` | lexicon, output, module |
| CycloneDX component `type`, AppStream component type | kept: what an output is to a reader | `category`, a member of `Module_Category` | output, module |
| nixpkgs `mainProgram`, npm `main` and `bin`, Cargo `default-run`, AppStream `launchable` | computed: the output named `default` is the main output | none | the output `default` |
| npm `deprecated`, a deprecated crate, an AppStream component that `replaces` another | kept: a reason, and what replaces it | `deprecated` | lexicon, output, module |
| nixpkgs `broken` | refused: a recipe that fails, fails, and the build says so; a flag beside it drifts from the build | none | none |
| nixpkgs `knownVulnerabilities`, CycloneDX `vulnerabilities` with the analysis of VEX | kept: identifiers, each with its state | `vulnerabilities` | output, module |
| nixpkgs `sourceProvenance` | computed from the inputs: an input that is a binary says so, and the provenance of an output is the set over the inputs of its recipes | `provenance` on an input source | the input |
| nixpkgs `platforms` and `badPlatforms`, npm `os` and `cpu`, Debian `Architecture`, PyPI `Operating System ::` | computed: the builder of the recipe fixes the target | none | the recipe |
| The rights that a program needs | computed: the module file holds the description of its exports, its imports and what it asks for; `lexicons.inputs` shows them for an output whose module the machine holds | none | the module file |
| Cargo `version`, npm `version`, OCI `version` and `revision`, CycloneDX `version` | computed: the pin names the tag or the commit | none | the pin |
| Cargo `name`, npm `name`, AppStream `id` and `name`, Debian `Package`, OCI `title`, CycloneDX `name` | computed: a parent names a lexicon by the name of its input, and an output by its field ([lexicon_inputs.md](lexicon_inputs.md), "The names of a lexicon") | none | the input and the output |
| Cargo `authors`, npm `author` and `contributors`, nixpkgs `maintainers` and `teams`, Debian `Maintainer` and `Uploaders`, AppStream `developer`, OCI `authors` and `vendor`, CycloneDX `authors`, `supplier`, `manufacturer` and `publisher` | refused: a list of people goes stale, and git records who wrote each line. A lexicon is data of a third party, so it gives a contact: `issues`, `security_contact` and `home` are addresses, which can name a team or a person, chosen by the author. The supplier of the bill of materials is the input source and the key that signs it | none | the input |
| Cargo `rust-version`, npm `engines` | computed: the pinned `modus` input names the release that the lexicon needs | none | the pin |
| Cargo `exclude` and `include`, npm `files`, Cargo `publish`, npm `private` | refused: a lexicon is its tree, named by its hash; a recipe takes the subtree that it needs, and a publication is a choice of the owner of the repository | none | none |
| Cargo `edition`, `build`, `links`, `workspace` | refused: they are settings of a build, which a recipe holds | none | the recipe |
| npm `dependencies`, Debian `Depends` and `Provides`, AppStream `provides`, CycloneDX `dependencies` | computed: the inputs of a lexicon and the inputs of each recipe; a module file lists its exports | none | the inputs |
| Debian `Priority` and `Essential` | refused: the plan of a principal says what runs | none | none |
| PyPI `Development Status ::` | refused: a state that the author writes once drifts; the release and `deprecated` say it | none | none |
| PyPI `Intended Audience ::`, `Programming Language ::`, `Natural Language ::` | refused: the audience is in the about sentence, the description rule refuses the language, and a module file holds its own texts of each language | none | none |
| AppStream `content_rating` | refused today: no plan filters on it; it waits for a plan that does | none | none |
| OCI `created` | refused: a time of the build breaks the reproducible build | none | none |
| CycloneDX `hashes`, `purl`, `cpe`, `bom-ref` | computed: the output hash and the recipe hash | none | the realisation |
| CycloneDX `pedigree` (ancestors, patches, variants) | computed: an input override and the patches of an outside source name it | none | the lexicon |
| Cargo `[package.metadata]`, CycloneDX `properties`, nixpkgs free attributes | refused: a free map of keys is a second language in a field; a field that a reader needs is a known field | none | none |
| nixpkgs `position` | computed: the evaluator gives the file and the line of each value | none | the evaluation |

## The chosen form

### The fields of a lexicon

```
lexicon {
  about         = "Compresses and unpacks files and streams.",
  license       = "MIT",
  documentation = "README.md",
  changelog     = "CHANGELOG.md",
  home          = "https://lexpkgs.example",
  issues        = "https://github.com/example/lexpkgs/issues",
  mark          = "branding/mark.png",
  subjects      = .Storage,
  keywords      = ["compression", "archive"],
  source        = here(),
  inputs        = { … },
  outputs       = {
    zstd = described(zstd_recipe, {
      about    = "Compresses data with the Zstandard format.",
      license  = "BSD-3-Clause",
      home     = "https://facebook.github.io/zstd/",
      category = .Library,
      keywords = ["zstd", "compression"],
    }),
  },
}
```

| Field | Lex type | Required | Refusals |
|---|---|---|---|
| `about` | Text | yes | empty; a line break; no full stop at the end; a second sentence, a full stop followed by a space and an upper-case letter (`Second_Sentence`); more than 160 bytes (`About_Too_Long`) |
| `license` | Text, an SPDX expression | yes | an expression that the SPDX grammar does not give (`License_Malformed`); an identifier or an exception that the SPDX License List does not have (`Unknown_License`); `NOASSERTION` and `NONE`; `LicenseRef-<name>` with no file `LICENSES/LicenseRef-<name>.txt` in the tree (`Path_Absent`) |
| `documentation`, `changelog` | Text, a path in `here()` | no | an absolute path, `..`, an empty part (`Path_Not_Valid`); no file at the path (`Path_Absent`); a file that is not Markdown (`.md`) |
| `home`, `issues`, `funding` | Text, an address | no | not `https:`; a user or a password in the address; a fragment |
| `security_contact` | Text, an address | no | not `https:` or `mailto:` |
| `mark` | Text, a path in `here()` | no | the refusals of a path; a file that is not a PNG; a picture that is not square |
| `screenshots` | list of `{ path, caption }` | no | the refusals of a path; a caption that breaks a rule of `about` |
| `subjects` | member set of `Subject` | no | a member that `Subject` does not have |
| `keywords` | list of Text | no | "Subjects and keywords" |
| `deprecated` | `{ reason, successor }`: a Text, and an address of the lexicon that replaces it | no | an empty reason; a successor that is not `https:` |

- **The bound of 160 bytes** is a plan value: the description of a page of the site is cut at 160 bytes, and one line of a search result holds it.
- **The form of an about sentence is checked; its truth is not.** The rule that it names no platform and no language is a rule of writing, which a reviewer applies. A list of refused words refuses real sentences too.
- **The SPDX License List** is pinned at one version in the source of modus, with its exceptions; a newer list comes with a release of modus. The evaluator holds it, so the check needs no network.
- **No `version`, no `name`, no `repository`, no authors**: the table above gives the place of each.

### The description of an output

`described(value, description)` is a name of the evaluation. It gives `value`, with an output description beside it.

- **It is the value for every use.** A force, a field read, an argument and an input see `value`. So `lexpkgs.zstd` stays the recipe, and a parent that gives `outputs = { zstd = lexpkgs.zstd }` keeps its description.
- **It changes no hash.** The canonical bytes over which a recipe hash, a tree hash or the identity of a reference is computed drop each description. So a correction of a sentence rebuilds nothing, and two outputs that differ by their about have one recipe hash.
- **It reaches any depth.** `catalog.modules.console` carries the description of its module, which the lexicon of modus takes from `module.lex`.
- **A parent can describe again.** `described(lexpkgs.zstd, { about = "…" })` replaces the whole description; no field is merged with the description below.
- **`with` gives a new value with no description.** A changed value is another value, and the description of the old value does not describe it.
- **Its fields** are `about`, `documentation`, `license`, `home`, `mark`, `screenshots`, `subjects`, `keywords`, `category`, `deprecated` and `vulnerabilities`, with the refusals of the fields of a lexicon. `license` absent means the license of the lexicon: an output that builds the work of the lexicon itself has its license. `deprecated` is `{ reason, replaced_by }`, where `replaced_by` is the name of another output of the same lexicon.
- **Each output of the first level has an about sentence**: an output with no description is refused with `Output_Without_About` and its name. `lexicons.new` takes the about sentence and the license as arguments, and writes them with the output `default`.

### Subjects and keywords

- **A subject is a member of the closed set `Subject`**: graphics, text, network, storage, security, processes, memory, time, sound, input, faults, kernel. A module file holds the set as 16 bits, a format property, and the manual filters on it. Two lexicons about one thing carry one subject. A new subject is a member that a release of modus adds.
- **A keyword is a free word**: lower-case letters of ASCII and digits, with `_` between two of them. The set of the subjects cannot name each field of each third party; a keyword can.
- **Refusals of a keyword**: an empty text, a character outside the form (`Keyword_Not_Valid`), a keyword twice (`Keyword_Twice`), a keyword that is the name of a subject (`Keyword_Is_A_Subject`): it goes in `subjects`, so the two never hold one word.
- **No list of recommended keywords.** A keyword that one lexicon writes and another does not costs a search little, because the search also matches the names and the about sentences. A list in the catalog is a third closed set beside the subjects.

### Vulnerabilities

- **A vulnerability statement** is `{ id, state, note }`. `id` is an identifier of the form of the OSV schema: `CVE-2024-3094`, `GHSA-xxxx-xxxx-xxxx`. `state` is a member of `Vulnerability_State`: `.Affected`, `.Not_Affected`, `.Fixed`.
- **Refusals**: an identifier of another form, one identifier twice, `.Not_Affected` with no note: a statement that a known flaw does not apply says why.
- **Its effect**: `recipes.build` and `plans.apply` refuse an output with an `.Affected` statement with `Known_Vulnerability` and its identifier, unless the call or the plan names that identifier in `accepted_vulnerabilities`. The bill of materials writes each statement as an analysis of VEX.
- **A database of vulnerabilities is not read here.** A lexicon at a pinned commit does not know a flaw found later. A scanner that compares the bill of materials with a database is planned work apart.

### Source provenance

- **An input says when it is a binary.** `github_release(…, provenance = .Native_Code)` and `archive(…, provenance = .Source)` state it: `provenance` is a member of `Source_Provenance`, `.Source`, `.Native_Code`, `.Firmware` or `.Bytecode`, and these two source functions require it, because a release file or an archive holds either. `github` and `git` give `.Source`, because a repository holds sources; a repository that holds a binary states it.
- **The provenance of an output is computed.** It is the set of the provenances of the inputs that its recipes reach, with the name and the size of each binary input. So each module of modus shows that it is built from source with one binary input: the toolchain seed. Tier 2 replaces the seed by the bootstrap seed, a binary of a few hundred bytes that a reader checks byte by byte, and the provenance then names that input and its size ([bootstrap.md](bootstrap.md), "Two tiers").
- **Why not a field of the output.** The author of an output can be wrong about an input three levels below. The inputs are the place where a binary enters.

### The module description

`module.lex` holds `about`, `subjects`, `keywords`, `category`, `deprecated` and `vulnerabilities` ([module_descriptions.md](module_descriptions.md), "The fields"). The other fields have their place: the license is the license of the lexicon with the license of the outside source, the documentation is the documentation of the module file and its page of the manual, a screenshot is the picture that `modustool screenshots` takes of the module, and the home is the home of the lexicon.

### The reader

- **The fields are known fields of the record of a lexicon.** `lexicon_declaration_of_evaluation` (`src/library/modus/contract/plans_recipes/service_records.fm`) keeps `source` and `development`, skips `inputs` and `outputs`, and reads each field of the metadata with its refusals. A field that it does not know stays refused with `Unknown_Field`.
- **A required field that is absent** is refused with `Missing_Field` and its name: `about` and `license`.
- **The paths are checked by the service `lexicons`**, which holds the tree: at `lexicons.update`, at `lexicons.new` and at each read of a lexicon by the service. A path with no file is `Path_Absent` with the path.

### Where the metadata is shown

- **`lexicons.inputs`** shows, for each input, its about sentence, its license, its provenance and the about sentence of each output; for an output whose module the machine holds, the rights that the module file asks for.
- **The console completion** shows the about sentence after each name of an output, as the palette shows the about of a command.
- **The manual** shows the about sentence, the subjects and the keywords of a module, which the build writes into the module file.
- **The bill of materials.** A command of the tool writes a CycloneDX document of a lexicon: one component for each output that a release gives, with its about, its license, its hashes, its provenance, its vulnerability statements and its dependencies, from the metadata and the recipe graph alone. `lexpkgs` reads `license` from the description of each output, not from a key of its own.

### The search

The index borrows names and descriptions from one immutable evaluation.
A new evaluation replaces the index, even if the principal reuses the
name. Pin changes alone do not change the descriptions. A record adds
its field names to the dotted path. Only a described value adds a result.

An isolated call carries 256 bytes per record. Keep the rank across
continuation rows. Split text at UTF-8 boundaries. Each row has room for
one full keyword and one subject. The optional offset counts rows, so a
caller can resume inside a result without keeping a cursor on the service.
Two paths to the same value stay distinct. A nested lexicon supplies
its own search fields, irrespective of the order of its fields.
Search never descends into a recipe argument or a list. For a host
search, the evaluator projects the declaration to descriptions. The VM
leaves the arguments of the recipe constructors unevaluated. The
projection is private to search and cannot serve as a build input.
When a description needs local imports or directory names, the host
supplies a tree of Lex files rooted at the selected folder. It excludes
generated files in build, version control data and symbolic links. A
package search must not read the contents of unrelated documents.

`lexicons.search(lexicon, words)` gives a Table: for each output that matches, its path, its about sentence, its subjects, its keywords and whether it is deprecated, best first.

- **What it reads.** The outputs of the lexicon, at each depth of records, and the outputs of each lexicon among them. It does not follow `inputs`: what a lexicon gives is its outputs, and a lexicon that offers an input re-exports it. For each output, its name, its subjects, its keywords and its about sentence, and the subjects, the keywords and the about sentence of its lexicon.
- **What it does not read.** The documents of `documentation` and the screenshots: each costs the fetch of a file for each output; and no recipe, which it never forces.
- **The words.** The text is split at the spaces, and each word is compared with no regard to case. An output matches when each word matches one of its fields.
- **The rank.** Each word takes the weight of the best field that it matches: the whole name of the output 32, the start of the name 16, a subject 8, a keyword 4, a word of the about sentence 2, a field of its lexicon 1. The fuzzy match of the console ([fuzzy_match.md](fuzzy_match.md)) gives a name that matches with gaps the weight 1. The score is the sum over the words. A deprecated output comes after each other output. Equal scores keep the order of the shorter path, then of the path.
- **The cost.** The evaluator keeps the index of the descriptions by the tree hash of the lexicon, so a second search on one tree costs no evaluation. The count of the outputs read and the time are printed as a measure.
- **On the host.** `modustool lex search <folder> <words>` runs the same package on a lexicon of the host, and `lexpkgs search image` is that command on the lexicon of `lexpkgs`.

## Refused forms

- **A pair `{ value, about }` for each output.** Each reader of an output then writes `.value`: `lexpkgs.zstd.value`.
- **`about` in the arguments of a recipe.** A correction of a sentence changes the recipe hash, rebuilds and re-signs.
- **A table of descriptions keyed by the names of the outputs**, beside `outputs`. It cannot reach `catalog.modules.console`, and a parent that re-exports an output loses its description.
- **A field `version`.** The pin and the tag give it; a field drifts from both.
- **A list of authors or maintainers.** It goes stale, and git keeps who wrote what. The contact is an address.
- **Free keywords only, or a closed set only.** A closed set cannot grow with third parties; free words alone let two lexicons about one thing use two words with no common filter. Both, with no word in both.
- **A field of the platforms.** One builder gives one target.
- **A free map of keys.** A second language in a field, which each reader parses its own way.

## Subtle points and hazards

- **A description is not a fact of a build.** `described` attaches text that people write; nothing checks that `about` tells the truth.
- **A dropped description stays dropped.** A parent that changes an output with `with` and wants it described writes `described` again.
- **The search forces records.** `catalog.modules` forces the name of each module description, which reads each `module.lex` ([module_descriptions.md](module_descriptions.md), "The consequences").

## The tests that must break the design

- **A name reused for a different evaluation.** Search a nested output twice
  through the service. Load a second evaluation under the same name.
  The old keyword must give no hit. The new one must name the new output.

- **A lexicon with no `about`**, and one with no `license`: `Missing_Field` with the name; nothing is entered.
- **`about` with two sentences**, with a line break, with no full stop, of 161 bytes; `about` of 160 bytes is accepted, last.
- **`license = "MIT OR"`**, `"GPL-2.0-only WITH Nonexistent-exception"`, `"Not-A-License"`, `"NOASSERTION"`, and `"LicenseRef-mine"` with no file of its text: each refused with its reason.
- **`documentation = "../README.md"`**, `"/README.md"`, `"README.txt"`, and a path with no file: each refused.
- **`home = "http://…"`**, an address with a password, `security_contact = "ftp://…"`: refused.
- **A keyword `"Image"`**, `"image-tools"`, `""`, `"graphics"` (a subject), and one keyword twice: each refused.
- **An output with no description**: `Output_Without_About`.
- **Two recipes that differ only by their description**: one recipe hash.
- **`described(described(v, a), b)`**: the description is `b`, whole.
- **`described(r, d) with { x = 1 }`**: the result has no description.
- **A vulnerability `CVE-24-1`**, one identifier twice, `.Not_Affected` with no note: refused. An output with an `.Affected` statement: `recipes.build` refuses it with `Known_Vulnerability`, then builds it when the call accepts that identifier.
- **`github_release(…)` with no `provenance`**: refused.
- **A field `version`** or `maintainers` in a lexicon: `Unknown_Field`.
- **A search with no match** gives an empty Table; a search of `"image"` over a lexicon whose output `image` is deprecated gives it after the other matches; a search forces no recipe, and the count of builds stays 0.

## The layers

1. **The metadata of a lexicon**, with the rename to `lexicon` of [lexicon_inputs.md](lexicon_inputs.md): the fields, their refusals, the SPDX License List, the reader, `described`, `provenance` on the inputs, and the display in `lexicons.inputs` and in the completion.
2. **The search**: `lexicons.search`, its index and `modustool lex search`.
3. **The bill of materials**, from the metadata and the recipe graph, and the vulnerability statements in `recipes.build` and `plans.apply`.

## State

Built:
- `src/library/modus/contract/lexicon_metadata` holding the closed enums `Source_Provenance` and `Vulnerability_State`, the pinned SPDX License List and Exceptions (`SPDX_LIST_VERSION`), recursive-descent SPDX expression parsing (`LicenseRef-<name>` support, `NOASSERTION`/`NONE` refused), and pure validators for `about`, relative `.md`/`.png` paths, square PNG marks, `https:`/`mailto:` addresses, `Subject` sets, keywords, and OSV vulnerability identifiers.
- `described(value, description)` and `Value_Tag.Described` / `Value_Tag.Flag_Set` in `declaration_eval` and `lex_evaluator`: transparent to value uses, dropped by `with`, replaced whole by outer `described(...)`, and stripped before recipe hashing and reference serialization so descriptions change no recipe hash.
- Required `provenance` on `archive(...)` and `github_release(...)` (defaulting to `.Source` on `github(...)` and `git(...)`).
- Lexicon and first-level output validation in `plans_recipes.lexicon_declaration_of_evaluation` (requiring `about`, `license`, and `described` on every first-level output while refusing unknown fields such as `version` or `maintainers`), plus the metadata fields on `lexicon.lex` and the repository application lexicons (`collatz`, `db_browser`, `store_explorer`).
- `lexicons.inputs` export returning lexicon `about`/`license`, pinned inputs with source provenance, and described outputs; console completion showing each output's `about` sentence beside its name; and `modustool sbom` reading Modus's `about`/`license` from root `lexicon.lex` plus `modustool sbom lexicon <folder>` writing a CycloneDX 1.6 document with VEX statements and path/`Mark_Not_Square` verification.

- The host and the service share `modus:lexicon_search`. The service checks the caller before each lookup. It keeps one index keyed by the hash of the canonical evaluation. The cache owns its bytes.

Left: enforce `accepted_vulnerabilities` inside `recipes.build` and `plans.apply`.

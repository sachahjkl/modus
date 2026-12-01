# Module descriptions: `module.lex` beside each module, and one recipe for each module

Each module folder holds `module.lex`, the one description of the module: its name, its imports, its form, its placement and the words that say what it is. The tool reads it through the one Lex evaluator, and the lexicon of modus reads it to make one recipe for each module. The table of the modules in the tool and the file `module.txt` of an outside module disappear.

The terms Module description, Module recipe, Subject, Output description, Toolchain seed, Output entry and Realisation are in [`docs/glossary/code.md`](../../../docs/glossary/code.md). The catalog of modus, the toolchain seed and the release of realisations are in [lexicon_inputs.md](lexicon_inputs.md); the recipes and the output entries are in [recipes.md](recipes.md); the words of the metadata (`about`, `subjects`, `keywords`, `deprecated`, `vulnerabilities`) are in [lexicon_metadata.md](lexicon_metadata.md).

## Purpose

- **One description of each module.** Today the description of a module is a row of the table of the tool, and for an outside module a `module.txt`. A recipe for each module needs the same facts in Lex. Two descriptions drift. One file read by both the tool and the evaluation cannot drift.
- **One recipe for each module.** A one-line change of a module rebuilds and re-signs that module and its importers, not the system. A consumer of one module fetches or builds that module and its imports, not the system.
- **The description is beside the code.** A reader of a module folder finds what the module is without the tool.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": the bytes of a module are a function of its recipe.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "12. Module metadata in flat tables, read through functions": the module file stays the one source of facts at run time. `module.lex` is an input of the build: the build writes its fields into the module file, and no process reads `module.lex`.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "19. A command is a function: no text between processes": `module.lex` is a declaration, read as typed records, never parsed as a text by its reader.
- [recipes.md](recipes.md), "An output entry as an input": an import is named by the recipe hash of the module that it imports, never by its output hash.
- [declarations.md](declarations.md), "The evaluation budget": the evaluation of the catalog stays inside the one budget.

## Where the description of a module lives today

| Place | What it holds | Count |
|---|---|---|
| `tools/modustool/foundation/module_table.odin`, `module_builds` | name, source folder, imports, children, kernel, entry, image, defines, library, target, disk, `only_in_image`, outside C source, category, tags, menu | 188 rows: 48 system, 6 applications, 12 libraries, 59 demonstrations, 60 tests, 3 kernels. Fields set: `imports` 73, `entry` 157, `image` 182, `defines` 50, `category` 48, `only_in_image` 20, `menu` 10, `disk` 4, `kernel` 3, `library` 3, `c_source` 2, `children` 1, `target` 0 |
| `src/outside/lexicons/*/module.txt` | name, imports, defines, library, target | 4 files: `core_probe`, `core_probe_panic`, `db_browser`, `store_explorer` |
| The package comment of each module | the first sentence, which the manual and the identity card of the site show | one for each module |
| The constant `MODULE_BUDGET` of the source | the stated budget | stays in the source |
| `tools/modustool/build/boot_volumes.odin` | the boot volumes: their kernel, their images, their keys | not a module description; it moves to the lexicon of modus with the boot images ("The boot images are recipes") |
| `tools/modustool/build/default_plan.odin` | the default budget of 8 modules in the plan of principal 0 | not a module description: a value of the default plan, with its reason beside it; it stays |
| `tools/modustool/build/library_imports_check.odin` | the rules of the imports of a source | not a module description: a rule of the repository; it reads the module descriptions where it read the table |

The budget stays in the source: the module states it in its own file ([module_budget_request.md](module_budget_request.md)), and the build counts it from there.

## The chosen form

### `module.lex`

The file `module.lex` is in the folder of the module, beside its Odin package. Its value is one `module_description { … }`, or a list of them when one source gives several modules. `here()` in it is the folder of the module ([lexicon_inputs.md](lexicon_inputs.md), "`here()` is the tree of its own declaration").

The compositor today, `{name = "compositor", source = SYSTEM_MODULE_SOURCES + "compositor", category = .Service, entry = true, imports = {DRAWING_MODULE, TEXT_RENDERING_MODULE}, defines = {DRAWING_THROUGH_MODULE}, image = true}`, becomes:

```
// src/modules/system/compositor/module.lex
module_description {
  name     = "compositor",
  about    = "Draws the window of each process on the screen.",
  form     = .Process,
  category = .Service,
  subjects = .Graphics,
  imports  = ["drawing", "text_rendering"],
  defines  = { DRAWING_THROUGH_MODULE = true },
}
```

One source with three kernels is one list, with `with`:

```
// src/modulus/module.lex
let kernel = module_description {
  name      = "kernel",
  about     = "Gives each process its memory, its processors and its handles.",
  form      = .Kernel,
  subjects  = .Kernel,
  placement = .Boot_Volume,
} in
[
  kernel,
  kernel with {
    name    = "kernel_without_return_check",
    about   = "The kernel with no check of the return address, for one machine test.",
    defines = { TEST_BUILD_SKIPS_THE_INSTRUCTION_ADDRESS_CHECK = true },
  },
  kernel with {
    name    = "kernel_edge_counters",
    about   = "The kernel with a counter at each edge, for the fuzzer of the operations.",
    defines = { KERNEL_EDGE_COUNTERS = true },
  },
]
```

### The fields

Each optional field has one default, and the table gives its reason. A field that the table does not have is refused with `Unknown_Field` and its name.

| Field | Lex type | Required or default | From today | Refusals |
|---|---|---|---|---|
| `name` | Text | required | `name` | not a Lex field name (`Name_Not_Valid`); two descriptions with one name in one lexicon (`Module_Name_Twice`, with both folders) |
| `about` | Text | required | the first sentence of the package comment | the form of an about sentence ([lexicon_metadata.md](lexicon_metadata.md), "The fields") |
| `form` | member of `Module_Form`: `.Kernel`, `.Process`, `.Library`, `.Callable` | required | `kernel`, `entry`, `library`: three booleans with four valid mixes become one closed set | a member that `Module_Form` does not have |
| `category` | member of `Module_Category` | the one category of the group of the folder; required in the group `system`, which allows three | `category` | a category that the group does not allow (the rule of today) |
| `subjects` | member set of `Subject` | the empty set | `tags` | a member that `Subject` does not have |
| `keywords` | list of Text | the empty list | none | [lexicon_metadata.md](lexicon_metadata.md), "Subjects and keywords" |
| `imports` | list of Text, in the order of the import table | the empty list: 115 of 188 rows import nothing | `imports` | a name that no description of the lexicon or of the catalog of its `modus` input has (`Unknown_Import`); a name twice; a cycle (`Import_Cycle`, with the chain) |
| `children` | list of Text | the empty list | `children` | a name that is not also in `imports`, or that no description has |
| `defines` | record of Boolean, Integer or Text | the empty record | `defines` | a value of another kind (`Define_Kind`) |
| `target` | member of `Module_Target`: `.Freestanding`, `.Modus` | `.Freestanding`: each module of the system | `target` | a member that `Module_Target` does not have |
| `placement` | member of `Module_Placement`: `.Boot_Images`, `.Data_Disk`, `.Boot_Volume`, `.Host_Test` | `.Boot_Images`: 158 of 188 rows | `image`, `disk`, `kernel` | a member that `Module_Placement` does not have |
| `boot_image` | Text | none: each boot image of the placement | `only_in_image` | a name that no boot image of the lexicon of modus has; a `placement` other than `.Boot_Images` |
| `outside_source` | Text | none | `c_source` | a name that no row of the reuse list has |
| `menu` | member of `Menu_Presence` | `.Listed`, as today | `menu` | a member that `Menu_Presence` does not have; a `menu` on a category that the start menu does not list |
| `deprecated`, `vulnerabilities` | records | none | none | [lexicon_metadata.md](lexicon_metadata.md) |

- **The source folder is the folder of the file.** No field names it, so the folder and the description cannot disagree. The module group comes from the folder, as today.
- **The order of the build is computed.** The table listed each module after its imports, by hand. The tool sorts the descriptions by their imports and refuses a cycle.
- **The about sentence moves from the package comment.** The build writes it as the first sentence of the documentation of the module file, and the package comment holds the rest. So the summary has one place, and the evaluation of the catalog reads it with no build.
- **No license field.** The license of a module of modus is the license of the lexicon of modus, joined with the license of the row of its outside source in the reuse list. Both have their place already; the identity card of the site reads them as today.
- **Names, not references, in `imports`.** A reference to another `module.lex` makes the file a function of the catalog. A name is resolved by the lexicon that holds the module, so one `module.lex` serves the system and an outside lexicon, whose names resolve against the catalog of its `modus` input.

### The tool reads `module.lex` through the one evaluator

- **The table of the tool disappears.** At its start, a command that needs the modules evaluates each `module.lex` under `src/modules` and `src/modulus`, with `modus:lex_evaluator` in mode `declaration`, as `declaration_eval` does on modus. The tool gets the same records that the lexicon of modus gets.
- **Why not a table generated from the files.** A generated Odin table is a third copy in the repository, with a step to run and a check that it is fresh. The evaluation of 188 files of 10 lines is an estimate of under 20 ms on the host; the tool prints it as the measure "the module descriptions" at each build.
- **The names that the tool uses stay names.** `DRAWING_MODULE` stays a constant of the tool, a name to look up, and the tool refuses a build where no description has it.
- **`module.txt` becomes `module.lex`.** `modustool module-build <folder>` reads `module.lex`, and refuses a folder that holds `module.txt` with a sentence that names `module.lex`. Nothing reads `module.txt` after this layer.
- **`Module_Tag` becomes `Subject`.** The glossary has the term Module tag for the first 4 bytes of the hash of a module file, and the code has `Module_Tag` for the words that the manual filters on: one word for two concepts. The words become subjects, in the code, the module file format and the manual.

### One recipe for each module

`modus.catalog.modules.<name>` is the module recipe of that module: a recipe whose output is the tree `{ module, debug }`, the module file and its debug object.

```
let module_recipe = (description, folder) => linux_build({
  inputs = {
    toolchain = toolchain,
    module    = folder,
    library   = subtree(here(), "src/library"),
    runtime   = subtree(here(), "src/runtime"),
    tool      = subtree(here(), "tools/modustool"),
  } with { for name in description.imports:
             "import_${name}" = field(modules, name).module },
  description = description,
  run = ["modustool", "module-build", "/inputs/module"],
})
```

- **Its inputs** are the toolchain seed, the tree of the module folder, the trees of the source library, of the runtime and of the tool, the module file of each import and of each child by its recipe hash and the entry `module`, and the outside source when the description names one. Each is a first-level input, as `Nested_Input` requires ([recipes.md](recipes.md), "An output entry as an input").
- **Its arguments** are the description and the build parameters: the optimisation mode, the checks of a test build, the debug information. A test build and a release build are two recipes.
- **The output description of the recipe** is the `about`, `subjects`, `keywords` and `category` of the description ([lexicon_metadata.md](lexicon_metadata.md), "The description of an output"): the catalog shows what each module is with no build.
- **Three new names of the evaluation.** `subtree(tree, path)` gives the tree or the file at a path of a tree, by its hash. `entries(tree)` gives the names of the entries of a tree node. `field(record, name)` gives the field of a record whose name is a Text, and refuses an absent name with `Unknown_Field`. Each reads the nodes on its path only, and has no effect. `declaration(subtree(here(), "…/module.lex"))` evaluates a module description.
- **The index of the names.** The lexicon of modus lists the folders of each group with `entries`, evaluates each `module.lex`, and makes the record `modules` from the names. A force of `modules.console` forces the field `name` of each description and the recipe of the console and of its imports, and nothing else. The evaluator keeps the index by the tree hash of `src/modules`, so a second force costs no parse.
- **The C tools are module recipes.** `modus.catalog.c.builder` is `modules.c_builder`, and `c.module(source, path)` is a recipe whose builder is `modules.c_builder.module`. The thin libc is not a module: its recipe is in `lexicon.lex`, over its source folder.

### The boot images are recipes

- **A boot image is a recipe over module recipes**: the kernel of its volume, the module of each description whose placement and `boot_image` select it, and the resources. The release boot image takes no description of the group `tests` and no `boot_image`, as `release_test_module_problem` refuses today.
- **The description of the boot volumes moves** from `boot_volumes.odin` to `images.lex`, which `lexicon.lex` reads, and the tool reads it through the evaluator, as it reads `module.lex`.
- **A recipe holds no secret.** The recipe of the release volume gives the image and its system description. The signature by the key of the publisher is an object that the job of the release adds beside it, with its own record. The test volumes use the test key, which the repository holds, so their recipe signs.

### The host build

- **The host tier builds with the same description.** The flake runs `modustool build`, which reads the same `module.lex` files and runs, for each module, the command of its recipe with the store paths of the toolchain. The check `toolchain` of the flake fails when those store paths do not give the pin of the seed ([lexicon_inputs.md](lexicon_inputs.md), "The lexicon of modus").
- **The flake keeps one derivation `systemBuild` in the layers 1 to 3.** The realisation that a release signs states "the recipe R gave the tree T". It holds when the host build gives T from the inputs of R, which the reproducible build and the check `reproducibleCheck` give. The incremental build of the tool already keeps a module whose inputs did not change.
- **Module derivations in the flake come later (layer 4).** One small derivation evaluates the `module.lex` files with the tool and writes the graph of the modules; the flake imports it and makes one derivation for each module, whose source is the module folder, the library, the runtime and the tool, and whose inputs are the derivations of its imports. A check of the continuous integration then rebuilds only the modules that a change reaches. It waits because it needs an import of a derivation at the evaluation of the flake, whose cost on `nix flake check` is a measure to take first, and because the layers 1 to 3 give the user what this one gives the continuous integration.

## The consequences

- **A local build of one module builds it and its imports.** `recipes.build(modus.catalog.modules.console)` with no realisation builds `text_rendering`, then `console`: two guest builds, each with the toolchain seed. The size of the seed and the time of one build are measures of layer 2.
- **Substitution for each module.** A machine takes the realisation of one module recipe and fetches one module file and its debug object. A realisation that the policy does not trust refuses that module only.
- **Reproducibility for each module.** `reproducibleCheck` compares each module, as today; a difference names one module recipe. In mode `Verify`, `Realisation_Disagreement` names one module.
- **What a change re-keys.** A change in the folder of `notes` changes 1 recipe of 188. A change of `text_rendering` changes its recipe and the recipe of each module that imports it: 67 of 188 today. A change of `src/library`, `src/runtime`, the tool or the seed changes each recipe of the system ([recipes.md](recipes.md), "The cost"). The cache holds each unchanged module file once; only the realisations are new.
- **The cost of a release.** The release publishes one realisation for each module recipe of the release boot image, the kernel and the C tools: an estimate of 130, where the design of one system recipe had 1. Each realisation adds a recipe object and a realisation record of under 1 KiB, and one signature of ED25519, which takes tens of microseconds. The module files are uploaded today already. So a release adds about 260 small puts, after `Has` queries of 64 hashes; at one round trip of 30 ms for each put on one connection, about 8 s. Layer 3 measures the time of the job `cache` before and after, and prints it.
- **The cost of an evaluation.** A force of the catalog reads the node of each group, the node of each module folder and each `module.lex`: about 400 small objects. The resource `modus_source` of the boot image holds them, so the evaluation needs no network: an estimate of 200 KiB more in the boot image, which layer 2 measures. The evaluation of 188 descriptions is an estimate of under 20 ms on modus, against the budget of 2^25 steps; layer 2 prints its count of steps.

## Refused forms

- **One system recipe.** One recipe whose command is the build of the tool. A one-line change rebuilds and re-signs the whole system, and a consumer of one module fetches or builds the whole system. The reason that chose it, "a recipe for each module needs the imports in Lex, a second description", disappears when the description is in Lex and the tool reads it.
- **The table in the tool beside a description in Lex.** Two descriptions of one module, which drift.
- **A table generated from the `module.lex` files.** A third copy, with a step to run and a check that it is fresh, for a cost of milliseconds that the evaluation pays.
- **The descriptions of the modules written by hand in `lexicon.lex`.** A second place, away from the code, and one file of 188 entries that each change of a module edits.
- **The imports read from the Odin source by the evaluation.** With it, the evaluator parses Odin: a second parser of a foreign language in the sandbox, and an evaluation that depends on it.
- **A name taken from the folder.** One folder gives three kernels and two planners of the script fonts, so a field names each module.
- **The budget in `module.lex`.** The module states its budget in its own file, and the build counts it from there ([module_budget_request.md](module_budget_request.md)).
- **The source library as one input for each package that a module reaches.** It needs the Odin imports in Lex, the second description refused above. The whole library is one input, and the cost is stated ("What a change re-keys"). A recipe that keeps its realisation when its output is unchanged is planned work ("Subtle points").

## Subtle points and hazards

- **A change of the library re-keys each module.** A realisation of the new recipe does not exist until a build. The cache keeps one object for each unchanged module file, so the cost is the builds and the new realisations, not the storage. A recipe resolved to the output hashes of its inputs, as the content-addressed derivations of Nix do, keeps the realisation of a module whose inputs gave the same bytes. It is planned work, with its own design.
- **An import is named by its recipe, so the import table follows.** The bytes of a module hold the hash of the file of each import. A change of an import that keeps its bytes keeps the bytes of the importer, but not its recipe hash.
- **The about sentence is written by people.** The reader checks its form, not its truth.
- **`lonely` imports a module that no boot image holds**, on purpose, so the loader refuses it. The tool does not refuse that import; a boot image recipe takes `lonely` and not `test_callee`, as today.

## The tests that must break the design

- **A field that `module_description` does not have** (`imports_of`): `Unknown_Field` with the name and the folder; nothing is built.
- **Two folders with one `name`**: `Module_Name_Twice` with both folders, before any build.
- **An import that no description has**: `Unknown_Import` with the name.
- **`a` imports `b`, and `b` imports `a`**: `Import_Cycle` with the chain, before any build.
- **A child that is not an import**, a `boot_image` that names no image, a `boot_image` with `placement = .Data_Disk`, a define whose value is a list, a `menu` on a test: each refused with its field.
- **A folder that holds `module.txt`**: refused with the sentence that names `module.lex`.
- **The move of layer 1**: each of the 188 module files of `modustool build` has the same hash before and after.
- **A change of one byte in the folder of `notes`**: the recipe hash of `notes` changes, and the 187 others keep theirs.
- **A change of one byte in the folder of `text_rendering`**: its recipe hash and the hash of each importer change, and no other.
- **The hash of each module recipe** that the tool computes on the host, against the hash that `declaration_eval` gives on modus for the same tree: one hash, or the release stops before the job `cache`.
- **A realisation of `console` signed by a key that the policy does not trust**: `Untrusted_Signer` for `console`; `text_rendering` substitutes, and `console` builds.
- **A force of `modus.catalog.modules.console`**, last: it parses each `module.lex` once, forces the recipes of `console` and `text_rendering` only, and builds nothing; the count of the objects that it read is printed as a measure.

## The layers

Each layer adds one capability to a system that works:

1. **`module.lex` replaces the table and `module.txt`.** The 188 descriptions and the 4 outside descriptions move into `module.lex` files; the tool reads them through the evaluator; the about sentence moves from the package comment; `Module_Tag` becomes `Subject`; the order of the build is computed. The module files keep their hashes, except the documentation part that the about sentence changes.
2. **Module recipes and the catalog of recipes.** `subtree`, `entries` and `field`; the lexicon of modus with `module_recipe`, `modules` and the C tools; the boot images as recipes over module recipes, and `images.lex` in place of `boot_volumes.odin`. It needs the layers 2 and 3 of [lexicon_inputs.md](lexicon_inputs.md).
3. **Realisations for each module at a release.** The job `cache` signs and puts one realisation for each module recipe of the release, and the resource `modus_source` holds the realisation of each module of the boot image.
4. **Module derivations in the flake**, for the continuous integration.

## State

Left: each layer above. Today the table `module_builds` of `tools/modustool/foundation/module_table.odin` describes the 188 modules, `module.txt` the 4 outside modules, and the flake builds the system as one derivation.

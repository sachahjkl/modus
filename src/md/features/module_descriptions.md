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

## Where the description of a module lived before layer 1

| Place | What it holds | Count |
|---|---|---|
| The table `module_builds` of the tool, which layer 1 deleted | name, source folder, imports, children, kernel, entry, image, defines, library, target, disk, `only_in_image`, outside C source, category, tags, menu | 188 rows: 48 system, 6 applications, 12 libraries, 59 demonstrations, 60 tests, 3 kernels. Fields set: `imports` 73, `entry` 157, `image` 182, `defines` 50, `category` 48, `only_in_image` 20, `menu` 10, `disk` 4, `kernel` 3, `library` 3, `c_source` 2, `children` 1, `target` 0 |
| `module.txt` of each outside module | name, imports, defines, library, target | 4 files: `core_probe`, `core_probe_panic`, `db_browser`, `store_explorer` |
| The package comment of each module | the first sentence, which the manual and the identity card of the site show | one for each module |
| The constant `MODULE_BUDGET` of the source | the stated budget | stays in the source |
| `tools/modustool/commands/boot_volume.fm` | the boot volumes: their kernel, their images, their keys | not a module description; it moves to the lexicon of modus with the boot images ("The boot images are recipes") |
| `tools/modustool/commands/build.fm` | the default budget of 8 modules in the plan of principal 0 | not a module description: a value of the default plan, with its reason beside it; it stays |
| `tools/modustool/commands/build.fm` | the rules of the imports of a source | not a module description: a rule of the repository; it reads the module descriptions where it read the table |

The budget stays in the source: the module states it in its own file ([module_budget_request.md](module_budget_request.md)), and the build counts it from there.

## The chosen form

### `module.lex`

The file `module.lex` is in the folder of the module, beside its Odin package. Its value is one record of the fields below, or a list of them when one source gives several modules. `here()` in it is the folder of the module ([lexicon_inputs.md](lexicon_inputs.md), "`here()` is the tree of its own declaration").

The record has no tag word such as `module_description { … }`. The name of the file says what the value is, and the reader of the tool and the index of the lexicon find the file by that name. A tag needs a new kind of value in the evaluator and in its canonical output: each module that holds the evaluator (the console, `declaration_eval`, the services of the plans, the recipes and the lexicons) changes its bytes, for a word that says a second time what the path says. A value that is not a record or a list of records is refused with `Not_A_Description`.

The compositor, `src/modules/system/compositor/module.lex`:

```
// It draws its screen in parts, one call of the drawing module for each
// part (src/md/api/picture.md).
{
  name = "compositor",
  about = "…",
  form = .Process,
  category = .Service,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
```

One source with three kernels is one list, with `with`. A `with` replaces a field and adds none, so the base holds `defines = {}`, which the others replace:

```
// src/modulus/module.lex
let kernel = {
    name = "kernel",
    about = "…",
    form = .Kernel,
    placement = .Boot_Volume,
    defines = {},
  } in
[
  kernel,
  // The same kernel with the check of the instruction address before a
  // return to a process skipped, for one machine of `test return_fault`.
  kernel with {
    name = "kernel_without_return_check",
    defines = { TEST_BUILD_SKIPS_THE_INSTRUCTION_ADDRESS_CHECK = true },
  },
  kernel with {
    name = "kernel_edge_counters",
    defines = { KERNEL_EDGE_COUNTERS = true },
  },
]
```

The comment above a record says why the module exists, as the comment above its row of the table said; the site shows it on the page of a module that is a build of another source with its own settings.

### The fields

Each optional field has one default, and the table gives its reason. A field that the table does not have is refused with `Unknown_Field` and its name.

| Field | Lex type | Required or default | From today | Refusals |
|---|---|---|---|---|
| `name` | Text | required | `name` | not a Lex field name (`Name_Not_Valid`); two descriptions with one name in one lexicon (`Module_Name_Twice`, with both folders) |
| `about` | Text | required | the first sentence of the package comment | empty (`About_Empty`), a line break (`About_Line_Break`), a full stop at the end (`About_Full_Stop`), a second sentence (`About_Second_Sentence`): the form of an about sentence ([lexicon_metadata.md](lexicon_metadata.md), "The fields"); the bound of 160 bytes waits for the about sentences written by hand ("The about sentence" below) |
| `form` | member of `Module_Form`: `.Kernel`, `.Process`, `.Library`, `.Callable` | required | `kernel`, `entry`, `library`: three booleans with four valid mixes become one closed set | a member that `Module_Form` does not have (`Unknown_Member`); a value of another kind, such as the Text `"Process"` (`Field_Kind`) |
| `category` | member of `Module_Category` | the one category of the group of the folder; required in the group `system`, which allows three | `category` | a category that the group does not allow (the rule of today) |
| `subjects` | list of members of `Subject`: `[.Graphics, .Time]` | the empty list | `tags` | a member that `Subject` does not have; a member twice (`Written_Twice`) |
| `keywords` | list of Text | the empty list | none | an empty Text; a keyword twice; the rest of [lexicon_metadata.md](lexicon_metadata.md), "Subjects and keywords", comes with the search |
| `imports` | list of Text, in the order of the import table | the empty list: 115 of 188 rows import nothing; `[]` is the same as no field | `imports` | a text that is not a name of a module (`Name_Not_Valid`); a name that no description of the lexicon or of the catalog of its `modus` input has (`Unknown_Import`); a name twice (`Written_Twice`); a cycle (`Import_Cycle`, with the chain) |
| `children` | list of Text | the empty list | `children` | a name that no description has (`Unknown_Child`); a name twice. A child is started, not imported: `replay_probe` starts `console` and does not import it, so a child need not be an import |
| `defines` | record of Boolean, Integer or Text | the empty record | `defines` | a value of another kind (`Define_Kind`). The build passes `NAME=value` in the order of the names, the order of the canonical output |
| `target` | member of `Module_Target`: `.Freestanding`, `.Modus`, `.Hex0` | `.Freestanding`: each Odin module of the system; `.Hex0` for the bootstrap seed (`src/bootstrap/hex0/module.lex`) | `target` | a member that `Module_Target` does not have; `.Hex0` with imports, children, defines, outside_source or a form other than `.Callable` |
| `placement` | member of `Module_Placement`: `.Boot_Images`, `.Data_Disk`, `.Boot_Volume`, `.Host_Test` | `.Boot_Images`: 158 of 188 rows | `image`, `disk`, `kernel` | a member that `Module_Placement` does not have |
| `boot_image` | Text | none: each boot image of the placement | `only_in_image` | a name that is not one of the boot images of a test, `operation_sequences`, `shortage`, `missing_console` and `plan_and_audit` (`Boot_Image_Unknown`); a `placement` other than `.Boot_Images` (`Boot_Image_Placement`) |
| `outside_source` | Text | none | `c_source` | a name that is not the work of an outside source of the tool, `chibicc` or `doomgeneric`, which the reuse list names (`Outside_Source_Unknown`) |
| `processes` | member of `Module_Processes`: `.Any`, `.One_On_The_Machine` | `.Any`: a principal starts as many processes of a module as it wants | none | a member that `Module_Processes` does not have; the field on a module that is not a process (`Processes_Form`). The build writes it into the header; the root service refuses a second start of a module that runs once ([start_policy.md](start_policy.md), "A module that runs once on the machine") |
| `menu` | member of `Menu_Presence` | `.Listed`, as today | `menu` | a member that `Menu_Presence` does not have; a `menu` on a category that the start menu does not list (`Menu_Category`) |
| `deprecated`, `vulnerabilities` | records | none | none | [lexicon_metadata.md](lexicon_metadata.md). Layer 1 has no reader of them and refuses them as unknown fields; the layer of the recipes reads them |

Between the fields, a kernel, and only a kernel, has the placement `.Boot_Volume` (`Form_Placement`). Over the descriptions of one build: two descriptions with one name (`Module_Name_Twice`, with both folders), an import or a child of no module, and a cycle through the imports and the children.

- **The source folder is the folder of the file.** No field names it, so the folder and the description cannot disagree. The module group comes from the folder, as today.
- **The order of the build is computed.** The table listed each module after its imports, by hand. The tool sorts the descriptions by their imports and their children, and refuses a cycle. Among the modules that are ready, the next is the one with the smallest name in the order of the bytes, so the order is a function of the descriptions and not of the order of the folders on the disk. The boot images, the debug image and the list of each step hold the modules in this order: a boot image of layer 1 holds the same entries as before, in another order.
- **The about sentence moves from the package comment.** The build writes the `about` of `module.lex` as the line of help of the module file, and the package comment is the documentation text. So the summary has one place, and the evaluation of the catalog reads it with no build.
- **No license field.** The license of a module of modus is the license of the lexicon of modus, joined with the license of the row of its outside source in the reuse list. Both have their place already; the identity card of the site reads them as today.
- **Names, not references, in `imports`.** A reference to another `module.lex` makes the file a function of the catalog. A name is resolved by the lexicon that holds the module, so one `module.lex` serves the system and an outside lexicon, whose names resolve against the catalog of its `modus` input.

### The tool reads `module.lex` through the one evaluator

- **The table of the tool disappears.** At its start, a command that needs the modules evaluates each `module.lex` under `src/modules` and `src/modulus`, with `lex:lex_evaluator` in mode `declaration`, as `declaration_eval` does on modus. The tool gets the same records that the lexicon of modus gets.
- **Why not a table generated from the files.** A generated Odin table is a third copy in the repository, with a step to run and a check that it is fresh. The read of the 185 files of the 188 modules takes 19 ms on the host; the tool prints it as the measure "the module descriptions" at each build. The tool reads the descriptions once in each process that needs them, the process of each module of a build too.
- **One pool memory for each thread.** The evaluator carves its pools again over the same memory at each evaluation, as the service `declaration_eval` does in its arena. With a new allocation of the 8 MiB of the pools for each file, the read took 240 ms: a page fault and a fill of zero for each file.
- **The reader is the one border.** It reads the canonical output, field by field, and turns each member into its enum there (`foundation.Module_Description`). Past it, the tool holds `Module_Form`, `Module_Placement` and the other enums, never a word.
- **The names that the tool uses stay names.** `DRAWING_MODULE` stays a constant of the tool, a name to look up, and the tool refuses a build where no description has it.
- **`module.txt` becomes `module.lex`.** `modustool module-build <folder>` reads `module.lex` with the same reader, and refuses a folder that holds `module.txt` with a sentence that names `module.lex`. The folder of an outside module gives one module; its imports are modules of the system that are not kernels; it is no kernel, and its placement is `.Boot_Images` or `.Data_Disk`, so it links the system library. Its folder is in no module group, so it states no category. Nothing reads `module.txt` after this layer.
- **`modustool check static` reads each description.** Each folder of a module group and the folder of the kernel has a `module.lex` that reads, and the descriptions of the build resolve.
- **`Module_Tag` becomes `Subject`.** The glossary has the term Module tag for the first 4 bytes of the hash of a module file, and the code has `Module_Tag` for the words that the manual filters on: one word for two concepts. The words become subjects, in the code, the module file format and the manual: `module.Subject`, `module.Subjects`, the field `subjects` of the header, and `Modus_Subject` in the C headers. The bytes of the field do not change.

### The about sentence

Layer 1 moves the about sentence as the build wrote it before: the first line of the comment before `package` of the first file that has one, cut at the first ". ", with no full stop. So each module file keeps its bytes, and the equality of the build before and after the move proves the move. The comment before `package` stays whole: it is the documentation text of the module file, and its first line says again what the about says.

A cut line is not always a sentence: the about of the compositor is the first line of the comment of `assistive.odin`, and 32 abouts are longer than the 160 bytes of [lexicon_metadata.md](lexicon_metadata.md). The reader checks the form that each of them has today, and the bound of the length waits for the about sentences written by hand, a work of the roadmap: that work rewrites each about, cuts the first sentence from the comment, and adds the bound. Each module file then changes its line of help, and no other byte.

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
  folder = "src/modules/system/console",
  mode = "debug",
  run = ["modustool", "module-build", "/inputs/module"],
})
```

- **Its inputs** are the toolchain seed, the tree of the module folder, the trees of the source library, of the runtime and of the tool, the module file of each import and of each child by its recipe hash and the entry `module`, and the outside source when the description names one. Each is a first-level input, as `Nested_Input` requires ([recipes.md](recipes.md), "An output entry as an input").
- **Its arguments** are the description and the build parameters: the optimisation mode, the checks of a test build, the debug information. A test build and a release build are two recipes.
- **The output description of the recipe** is the `about`, `subjects`, `keywords` and `category` of the description ([lexicon_metadata.md](lexicon_metadata.md), "The description of an output"): the catalog shows what each module is with no build.
- **Three new names of the evaluation.** `subtree(tree, path)` gives the tree or the file at a path of a tree, by its hash. `entries(tree)` gives the names of the entries of a tree node. `field(record, name)` gives the field of a record whose name is a Text, and refuses an absent name with `Unknown_Field`. Each reads the nodes on its path only, and has no effect. `declaration(subtree(here(), "…/module.lex"))` evaluates a module description.
- **The index of the names.** The lexicon of modus lists the folders of each group with `entries`, evaluates each `module.lex`, and makes the record `modules` from the names. A force of `modules.console` forces the field `name` of each description and the recipe of the console and of its imports, and nothing else. The evaluator keeps the index by the tree hash of `src/modules`, so a second force costs no parse.
- **An editable Formula module.** The caller passes its own source tree and description to `modus.catalog.formula.module`. Only the caller knows which tree an edit changed. The catalog supplies the debug mode, dependency recipes and pinned toolchain from its own tree. The folder under `src/modules/applications` names a compiler path, not a lookup in that tree. Use the same recipe constructor for both sources so the builder needs no new authority.
- **The C tools are module recipes.** `modus.catalog.c.builder` is `modules.c_builder`, and `c.module(source, path)` is a recipe whose builder is `modules.c_builder.module`. The thin libc is not a module: its recipe is in `lexicon.lex`, over its source folder.

### The module build before the toolchain seed

The native comparison builds a fixed set of outputs. It does not register a general builder with the recipe service. Each module has a recipe with explicit inputs:

```
module_build({
  compiler = subtree(here(), "vendor/formula_compiler"),
  standard_library = subtree(here(), "vendor/std"),
  trame = subtree(here(), "vendor/trame"),
  trame_vendor = subtree(here(), "vendor/trame_vendor"),
  module  = subtree(here(), "src/modules/system/console"),
  library = subtree(here(), "src/library"),
  runtime = subtree(here(), "src/runtime"),
  tool    = subtree(here(), "tools/modustool"),
  import_text_rendering = modules.text_rendering.module,
  description = description,
})
```

- **`module_build` is a name of the evaluation.** It gives a recipe whose builder is `module_builder_hash()`, the BLAKE3 key of the context `"modus builder module v1"`, as `inputs_tree_builder_hash()` names the builder of the inputs tree. Its first-level trees and output entries are its inputs; the other fields are its arguments.
- **The host release builder has a separate identity.** The kernel, the external Formula builder and outside C programs other than chibicc use the key derived from `modus builder release module v1`. Their build programs differ from the isolated module compiler. A client can substitute these outputs without asking the isolated builder to execute an unsupported program.
- **An installed module retains its publisher.** The image signature authenticates the selected key and files. The cache signature binds a recipe to both output entries. Replacing this tree with a module alone loses the debug object and changes the identity of the output.
- **A cache miss starts an isolated builder.** The module builder key identifies the contract, not the file. The signed boot image selects the implementation named `formula_builder`. The service checks its file hash, module format and `build` export before sharing any store. An image without that implementation can still use a cached output. A local build on that image gives `Builder_Absent`.
- **The catalog build.** Lex names the module folder, the source trees, the mode and the builder identity. The builder derives the program from the description and module text. It reads import names, hashes and memory costs from the resolved module files. The host and the builder use the same generator over borrowed texts. Only the builder selects the compiler source paths. An import is the output entry of a separate recipe, never a reference file from the host.
- **A child is a build dependency, not an import.** Check its module and hash before compiling the parent. Only imports add slots and memory costs. Pass the canonical Boolean, decimal integer and text values of `defines` to Formula. A different value changes the recipe identity.
- **Publication follows a fresh build.** The probe writes each canonical recipe, module, debug object and output tree as a closure stream on its scratch disk. Only the host signs. It checks every record and the two tree entries, then publishes the objects before the signed realisation. A separate reader verifies the signature and each frame against the disk. Test variants never enter the streams. The cache tools use Formula’s `std:crypto/ed25519` for signatures and `std:crypto` to clear key material.
- **The compiler and tool must match the signed builder.** The builder checks the hashes of `compiler`, `standard_library` and `tool` before compilation. It emits `module` and `debug` from one compilation. The reference modules stay outside the builder.
- **The compiler is an input.** The trees `compiler` and `standard_library` hold the pinned Formula sources and library. A change to either tree changes each module recipe. The native comparison uses those same trees. The recipe identifies the sources, not a proof of the bootstrap seed.
- **Why not `linux_build` with no seed.** A guest recipe names its kernel and its initial archive by their hashes, which only the seed gives. A recipe that names no kernel is not a guest recipe.
- **The imports are first-level inputs** named `import_<name>`, and the children `child_<name>`, each the entry `module` of the recipe of that module; the outside source is the input `outside_source`, the tree of `src/outside/<name>`.
- **The C compiler recipe** names the resolved source tree as `outside_source`.
  It contains the patched units, headers, self-host support and the seed
  module. The recipe hash therefore covers the exact compiler that reads
  the C sources. The builder checks the seed against its own pin before
  loading it. It rejects a missing tree, extra inputs or an unknown work.
  Both builders use the same ordering, assembler and binding generator.
  The native builder passes the image and rebases in memory.
- **The index of the names.** `lexicon.lex` lists the folders of each group with `entries`, reads each `module.lex` with `import`, and makes the record `modules` with `from_entries`. A name of an import that no description has is refused by `field` with `Field_Unknown` and the name, and a cycle of imports stops with `Cycle_Detected`: the recipe of a module forces the recipe of each import. The tool refuses both before a build with `Unknown_Import` and `Import_Cycle`, with the folder and the chain; the evaluation of the lexicon of modus refuses them again, so a lexicon on a tree that the tool never read cannot hold either.

### The boot images are recipes

- **A boot image is a recipe over module recipes**: the kernel of its volume, the module of each description whose placement and `boot_image` select it, and the resources. The release boot image takes no description of the group `tests` and no `boot_image`, as `release_test_module_problem` refuses today.
- **The description of the boot volumes moves** from `boot_volumes.odin` to `images.lex`, which `lexicon.lex` reads, and the tool reads it through the evaluator, as it reads `module.lex`.
  For the minimal boot test, placement determines eligibility. An ordered list in `images.lex` selects the files. A catalog entry resolves each selected name in the requested mode. This keeps the minimal image independent of old files in the build directory. The kernel is separate from the module list. The minimal test has no resources. The ordinary desktop assembles the unsigned pair offline. The host checks both files against its selected inputs before signing the minimal image.

  The serial console and its cache consumer use one selection. An import
  belongs in the list even when a test process imports it too. Otherwise
  a test can hide a missing part of the ordinary image. The console uses
  serial_terminal without a compositor or another terminal renderer.
  Normal and rescue startup use the same list. The public tree is empty.
  Test processes and their private resources follow the selected files.

  The desktop selection resolves the kernel and each ordinary module to
  the module entry of a recipe in the same mode. Its list includes imports
  and starts with root. The host builds the Formula builder separately
  because its compiler pins come from the full source tree. It occupies
  the last module slot. Test images add their own modules and grants.
  The build directory never selects a file.

  The resource list names the files in signing order. An optional file
  can be absent when its source is absent. The list selects the files;
  the encoders still own their formats. Generate image_tree last from
  the selected bytes. Check the encoded image against the selected files
  before writing the boot volume. A declaration-only catalog resolves
  recipes but cannot prove the identity of compiled bytes.

  The ordinary desktop carries its source catalog and development modules.
  The offline test boots that same volume. Only the host keeps the reference
  files and the expected hashes. The guest builds the unsigned desktop
  payload before the host adds the catalog and its signed input list.
  Including the catalog in its own recipe creates a hash cycle.
  The native producer runs the same probe that the target contains.
  Carry the bytes before and after that module instead of embedding it
  twice. Reinsert the running module before comparing the complete image.
  The second generation boots with the ordinary desktop working budget.
  Account separately for the loaded EFI program and the image it hands
  to the kernel. Their size follows the volume, including the probe.
  On the host, read the reference disk only after the producer exits.
  Test fixtures and private resources never enter the input list.

  The desktop also carries a second declaration addressed by hash.
  It pins the generated Formula builder and the encoded resources as
  exact blob inputs. Its reference to the source catalog is one way:
  adding the declaration cannot change the recipes it names. Only the
  resource hashes in the signed desktop_inputs list are available to
  Recipes. The kernel is a separate input. Never export arbitrary private
  boot resources by hash.

  Recipe field names are identifiers. A resource pair binds an input field
  to a relative image path. Both orders and all paths enter the recipe.
  The host assembles the ordinary desktop without test modules or grants.
  The guest must return the tree of those exact two unsigned files.
  The test disk covers simultaneous input, output and frozen copies in
  addition to the development store. The signing key stays on the host.
  The unsigned assembly stage takes each file as a first-level recipe input. The order of modules and resources is a separate argument because recipe inputs sort by name. The kernel contributes to the description, never to the list of files in the image.
  Both builders use the same encoder over caller-owned memory. The outputs are the boot image without the two proof resources and its system description. The signing stage binds that description to the selected bytes. It rejects a mismatch before adding either proof resource. A private signing key never enters the assembly stage.
  The normal build and both compiler stages of the bootstrap proof use the same selection and signing path. A module filter adds compilation targets without changing the boot image. Desktop resources belong to desktop images.
- **A recipe holds no secret.** The recipe of the release volume gives the image and its system description. The signature by the key of the publisher is an object that the job of the release adds beside it, with its own record. The test volumes use the test key, which the repository holds, so their recipe signs.

### The host build

A callable export can return an integer directly. Its signature is part of the module even when it needs neither an error record nor a result buffer. Otherwise the console sees a command with no arguments and no result.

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
- **A tag word `module_description { … }` on the value.** A new kind of value of the evaluator and of its canonical output, which changes the bytes of each module that holds the evaluator, for what the name of the file says.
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

- **A field that a module description does not have** (`imports_of`): `Unknown_Field` with the name and the folder; nothing is built.
- **Two folders with one `name`**: `Module_Name_Twice` with both folders, before any build.
- **An import that no description has**: `Unknown_Import` with the name.
- **`a` imports `b`, and `b` imports `a`**: `Import_Cycle` with the chain, before any build.
- **A child that no description has**, a `boot_image` that names no image, a `boot_image` with `placement = .Data_Disk`, a define whose value is a list, a `menu` on a test: each refused with its field.
- **A value that is not a description**: an Integer, a Text, a list with a Text, a `lexicon { … }`, an empty list: `Not_A_Description` or `Empty_List`.
- **A folder that holds `module.txt`**: refused with the sentence that names `module.lex`.
- **The move of layer 1**: each of the 188 module files of `modustool build` has the same hash before and after.
- **A change of one byte in the folder of `notes`**: the recipe hash of `notes` changes, and the 187 others keep theirs.
- **A change of one byte in the folder of `text_rendering`**: its recipe hash and the hash of each importer change, and no other.
- **The hash of each module recipe** that the tool computes on the host, against the hash that `declaration_eval` gives on modus for the same tree: one hash, or the release stops before the job `cache`.
- **A realisation of `console` signed by a key that the policy does not trust**: `Untrusted_Signer` for `console`; `text_rendering` substitutes, and `console` builds.
- **A force of `modus.catalog.modules.console`**, last: it parses each `module.lex` once, forces the recipes of `console` and `text_rendering` only, and builds nothing; the count of the objects that it read is printed as a measure.

## The layers

Each layer adds one capability to a system that works:

1. **`module.lex` replaces the table and `module.txt`.** The 188 descriptions and the 4 outside descriptions move into `module.lex` files; the tool reads them through the evaluator; the about sentence moves from the package comment; `Module_Tag` becomes `Subject`; the order of the build is computed. The move keeps the hash of each module file, and each boot image holds the same entries in the computed order. The rename of the type changes no name in a module file, but the compiler places the code of a package by the hashes of its type names: 99 module files that compile the package `module` in keep their sizes and get new hashes.
2. **Module recipes and the catalog of recipes.** `subtree`, `entries` and `field`; the lexicon of modus with `module_recipe`, `modules` and the C tools; the boot images as recipes over module recipes, and `images.lex` in place of `boot_volumes.odin`. It needs the layers 2 and 3 of [lexicon_inputs.md](lexicon_inputs.md).
3. **Realisations for each module at a release.** The job `cache` signs and puts one realisation for each module recipe of the release, and the resource `modus_source` holds the realisation of each module of the boot image.

The development desktop evaluates the module entries of its own catalog together. The build mode selects the catalog field. The order of the input list pairs each recipe with the bytes of its module in this image. Sorting follows this pairing. Missing, duplicate or unrecognised entries stop the build. The image signature covers the table; it is not a cache publication.

An outside source in this table means the prepared files that the build read. The catalog substitutes those files for the packaging folder. The compiler source additionally carries the seed, separate from the compilation units.
4. **Module derivations in the flake**, for the continuous integration.

## State

Done: layer 1. The 185 files `module.lex` describe the 188 modules, and the 4 outside modules have one each; `tools/modustool` reads them.

Done, layer 2 less the boot images: `subtree`, `entries` and `field`; `lexicon.lex` at the root with `module_recipe`, `modules` and the C tools, whose builder is the module build ("The module build before the toolchain seed"); the output entries of a recipe, which the service `recipes` realises from its local store or a cache before a build. Host tests: `tools/modustool/commands/build.fm` checks one recipe for each description that the tool reads, the refusal of an import of no module, of a cycle and of a name twice, the re-key of one module and its importer and no other, and that collatz forces the 4 module recipes of the C tools of all the catalog and realises those 4 and no other. The evaluation of the catalog reads the descriptions in about a second on the host, most of it the hash of the files of the repository.

Left: the toolchain seed and the guest build of a module recipe; the layers 3 and 4; the about sentences written by hand. The flake builds the system as one derivation.

# A module from a source outside the repository

A developer writes a module for the system in a folder of another project. The tool of the system builds the module file and the debug object from that folder. The developer keeps no copy of the sources of the system and changes no line of them. This file is the design of that build.

The term outside module is in [`docs/glossary/communication.md`](../../../docs/glossary/communication.md), "Outside module", and the term module description in [`docs/glossary/code.md`](../../../docs/glossary/code.md), "Module description". The layout that this design builds on is [repository_layout.md](repository_layout.md).

## The constraints

- **One build path.** An outside module passes the two steps of a module of the system, in the same procedures, with the same commands. A second path would give a module that the checks of the system never proved.
- **No change of the system.** The system gets no description of an outside module. A folder of the system gets no file.
- **No fact of the host in an output.** The module file and the debug object hold no path of the computer of the developer, as for a module of the system.
- **The tool reads the file of the developer exactly.** A line that the tool does not know stops the build. The tool guesses no field.
- **An import names a hash.** The import table of a module holds the hash of the file of each import. So the build needs the built file of each import, not only the sources of the system.

## What the developer has

1. A folder with one Odin package: the sources of the module, and its assembly files if it has some. The sources import the packages of the system from the source library `modus`, with the lines of a module of the system.
2. In that folder, the module description `module.lex`.
3. A checkout of the system. For a module with an import, the checkout is built: the build of the system wrote the file of each module. The SDK of a release will take the place of the checkout: the parts of a built checkout that this build reads, at the same paths, with no Nix ([sdk.md](sdk.md)).

### The module description

The file is the module description of a module of the system, in the same form, read by the same reader ([../features/module_descriptions.md](../features/module_descriptions.md), "The fields"):

```
{
  name = "my_process",
  about = "Shows the rows of a table",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
```

A module that draws text imports `text_rendering`: it compiles the fast part of the text in, and calls that library module for each line that is not simple ([../features/text_rendering.md](../features/text_rendering.md), "Where the written shaping lives").

The rules of an outside folder, beside the rules of each description:

- **One module.** A list of two descriptions is refused: the folder gives one module file.
- **Its imports are modules of the system** that are not kernels. An outside module does not import another outside module.
- **No kernel, and a placement that links the system library.** `form = .Kernel` is refused, and the placement is `.Boot_Images` (the default) or `.Data_Disk`. The link gets the assembly files of the system library, as for each module of a boot image; it drops the procedures that the module does not call, so a module that does not use the system library pays nothing.
- **No category.** The folder is in no module group, so the description states none.
- **`module.txt` is refused** with a sentence that names `module.lex`.

Why this form:

- One form and one reader for each module, of the system or of a developer. A copy of a module of the system takes its `module.lex` with it, with no change, as the proof of the check does.
- The fields are typed members: a field that the tool does not know, a member that names no member and a value of another kind each stop the build, with the file and the field.

The forms that were refused:

- **A file of `key: value` lines, `module.txt`.** It was the first form: a second form beside the description of a module of the system, with a reader of its own, and a copy of a module of the system needed a file written by hand.
- **Arguments of the command** (`--name`, `--import`). The fields belong to the module, not to one run. A build that a developer types two times must give the same file.
- **A file in the syntax of Odin**, read with the parser of the compiler. The file would sit in the folder of the package. With the suffix of a source, the compiler compiles it. With another suffix, it is still a second language for a few fields.
- **A table in Markdown, JSON or TOML.** Each needs a reader that accepts more than the fields, and the project has none for a build input.
- **A description in the folder of the system.** It is a change of the system for each module of each developer.

## Where the tool finds the system

The tool runs in the folder of the system. Each path of a source of the system in the tool is a path from that folder, and the build keys, the debug objects and the messages depend on it. So the build of an outside module keeps that rule and moves the process:

1. The command reads the folder of the module and the output folder as the developer typed them, and makes each an absolute path with its links resolved.
2. It changes its working folder to the folder of the system.
3. It builds, with the folder of the module as the source of the description.

The folder of the system is, in this order: the argument `--system`, the environment variable `MODUS_SYSTEM`, the folder where the command runs. The SDK adds one place before the last: the SDK that holds the binary that runs ([sdk.md](sdk.md), "Where the tool finds the system").

The command `modustool` of the flake runs the binary `build/tool/modustool` of the folder of the system, and compiles it first when it is absent; the binary compiles itself again when its sources changed ([repository_layout.md](repository_layout.md), the tool built once). The command reads `MODUS_SYSTEM` to find that folder, because it runs before the tool reads an argument. A developer who uses the command of the flake sets the variable. A caller that runs the file of the tool itself can give `--system`.

The forms that were refused:

- **A path of the system in each constant of the tool.** Each of about a hundred paths would take a prefix at run time. A path that is missed reads a folder of the developer with no error.
- **The system from the store of Nix** (a run of the flake with no checkout). The store is read-only: the tool cannot compile itself there. A module with an import needs the built modules of the system, which the store does not hold. The machine that runs the module needs the same built system. So a checkout is not a cost that this form removes. The SDK removes it in another way: a release ships the built modules and a tool that does not compile itself.
- **A copy of `src/library` and `src/runtime` in the project of the developer.** The copy is the thing that the source library was made to end.

## Where the outputs go

The output folder is the argument `--out`, or the folder `build` in the folder of the module. The build writes there, and nowhere in the system. The command of the flake writes the compiled tool in the folder `build` of the system, as for each command. The outputs:

- `<name>.module` and `<name>.debug`;
- the folder `<name>`, with the files between the steps (the LLVM IR, the objects, the linked file).

The folder `build` is inside the folder of the package. The compiler reads the sources of one folder and not of the folders under it, so the outputs are no sources.

**The file of an import** is read in the folder of the modules of the build of the system. The tool has one more setting for it, beside the folder of the outputs: for a module of the system the two are the same folder.

**No build record.** The build of an outside module always runs its two steps. The incremental build compares the inputs of 90 modules; for one module the compare saves little, and a record in the folder of a developer is one more form to keep.

## The path of a source in the debug object

A debug object names each source file by a path that is not a path of the host: from the root of the repository for a source of the system, with the name of its library for a source of the compiler. A source of an outside module is in neither.

The chosen form: the path from the folder that holds the folder of the module. The file `main.odin` of the folder `/home/someone/projects/my_process` is `my_process/main.odin`. A stop report and the debugger then show the name that the developer gave the folder, and no folder above it.

- The rule for the folder of the module is read before the rule for the root of the repository. In the check of the project, the folder of the example is inside the repository.
- The writer of the debug object refuses an object whose bytes hold the folder above the folder of the module, as it refuses the folder of the build.
- Refused: the name of the module in place of the name of the folder. Two files of two folders would get one path only when the developer chose so, and the name of the folder is what an editor shows.

## What is checked

The rules that hold for each module, of the system or not. Each is a part of the one build path:

| Rule | Where it is held |
|---|---|
| Each function keeps its frame pointer | The command that makes the object |
| No thread-local data | The conversion |
| Each declaration of an import agrees with the description of its export, and each called import has a compared declaration | The conversion |
| A library module has no segment that the loader writes and that is read-only after the load | The conversion |
| No path of the host in the debug object | The writer of the debug object |
| The vet of the compiler (no shadowed local, no unused import) | The compile command |

The vet is a choice of the project more than a rule of the module contract. It applies because the build path is one, and a second compile command for an outside module was refused with the second path.

One rule is new, and is for an outside module only:

- **Each source that the compiler read is in one of three places**: the folder of the module or a folder under it, the source library `modus`, the libraries of the compiler. The tool reads the list that the compiler writes, after the compile step and before the conversion. A source in another place stops the build with its path.
- **Why this is complete.** A relative import that leaves the folder of the module (`"../shared"`), an import of the kernel through a path with `..` after the name of the library, and a source library of another name each put a file outside the three places in the list.
- **What it allows.** A package of the developer in a folder under the folder of the module, with a relative import. The rule of the sources of the system (a relative import only in a host test and in the copy of the cryptography) is a rule of that repository.
- Refused: a read of the import lines with the parser before the compile, as for the kernel. It reads files that the compiler does not compile (a host tool of the developer in a folder below), and the list of the compiler is exact.

The rules of the repository of the system that the tool does not apply to an outside module: the rule of the comments, the rule of the names, the rule of the imports of the sources of the system, the check of the fixed addresses, the checks of the documents. They are rules for who writes the system.

## The proof in the check, and its limit

`modustool check` builds two outside modules, each from a copy of a module of the system:

- `tally`, a module with no import;
- `agenda`, a module that imports `calendar`.

For each, the check copies the sources and the `module.lex` with no change to a folder outside `src`, and starts the tool as a second process in the folder of the copy, with the argument `--system`. So the check passes the path that a developer types: the read of the file, the change of the working folder, the two steps. Then it reads the module file and proves:

1. the loader of the system accepts the file (`module.validate`);
2. the file has the name, the parameters and the result of each export of the module of the system, and the same line of documentation;
3. the import table names the hash of each import of the build of the system;
4. the debug object is there, no path of it starts with `/`, and it names a source of the copy by the name of the folder of the copy.

**Why the bytes are not compared.** The compiler orders the procedures of a module by the path of its packages ([repository_layout.md](repository_layout.md), "The hazards of a move"). The package of the copy has another path than the package of the system, so the order can differ with the same procedures. The check prints the two hashes and says whether they are equal. It is a line of fact, not a condition.

**The test that breaks this design on its first day** is the second example. A module with an import needs the file of the import from the folder of the system while its own file goes to the folder of the developer, and the check of the declarations must find a source that is in no folder of the system. A design with one folder for both fails on it.

The limit: the examples are copies inside the folder of the build. A folder on another disk, or a path with a link, passes the same code after the path is resolved, but the check does not run it.

## Built and left

Built: a machine that runs the module (the command `module-disk` writes a data disk whose store of the module files holds module files, and the root service starts a disk process by its hash, with no grant: the boot image, its system description and its build record do not change); the debug object of the module in that machine (`module-disk` writes it beside the module file, and the debugger reads it at an attach, and for the stop report of the module that the root service keeps after a fault: [`../features/debug_object_of_a_disk_process.md`](../features/debug_object_of_a_disk_process.md)); the command `module-build`, the module description of an outside folder, the three settings of the process (the folder of the outputs, the folder of the imports, the folder of the outside source), the rule of the three places, the path of an outside source in a debug object, the variable `MODUS_SYSTEM` in the command of the flake and a development shell with the build tools and no hook of the repository, the proof with two examples.

Left:

- **An import of another outside module.** An import names a module of the system. A developer with a library module and a module of their own that imports it needs a second place for the file of an import. The roadmap holds this work.
- **A module in another language.** The description of the exports comes from the Odin source. The path of the other languages, through the language bindings, is in [sdk.md](sdk.md), "Other languages".

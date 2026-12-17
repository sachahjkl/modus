# Source modules and modules

## Purpose

The unit of code of formula is the source module: a folder of source files with one scope. A source module builds to a module, the binary of the contract of modus, which a cache keeps by its key. A project names each source module that it uses by a pin, the form that modus already uses for its inputs.

## The terms

Each word has one meaning in formula and in modus:

| Term | Meaning |
|---|---|
| Source module | A folder of formula source files. Each file starts with `#module name`. The files share one scope. It is the package of Odin |
| Module | The binary: position-independent machine code with its tables, named by the hash of its bytes, as the glossary of modus defines it |
| Module file | The file that holds a module |
| Root | The source module that an output builds. The output gets what its root reaches |
| Included source module | A source module that a root imports as source: its code is compiled into the module of the root |
| Imported module | A module that a root calls through its exports, by its hash |
| Key | The BLAKE3 hash of everything that a module depends on ("The cache", below) |
| Pin | The record that fixes a source that a project does not own: its address, its commit, and the BLAKE3 hash of its tree |

- **How a reader tells them apart.** "Source module" always has its first word. "Module" alone is the binary. The directive `#module` at the top of a file names the source module of the file, and leaves `module` free as an ordinary identifier.
- **No "package".** Odin calls a folder a package. formula calls it a source module, so one word family names the code and its binary. The translator writes `#module` in place of `package` ([../infrastructure/translator.md](../infrastructure/translator.md)).

## Two ways to use a source module

| Way | How the build program says it | What crosses the border | Cost |
|---|---|---|---|
| Included (the default) | `#import "collection:name"` or `alias :: #import "collection:name"` in the source | Everything: polymorphic procedures, constants, inlining, the context | The code is in each module that includes it |
| Imported module | `module_import(w, "collection:name")` | The exports, in the call form `"c"` of the contract of modus: no polymorphic procedure, no inlining | One indirect call for each call; the code is in one module, loaded once |

- **The default is the inclusion.** A library of modus (`modus:system`) is included in each module today: its procedures are small, and the code of the system relies on their inlining.
- **An imported module** is the form "a library as a module" of the contract of modus: the importer has an import slot for each export it calls, filled by the loader. The importer names the module by its hash, never by a path.

## The loading of source modules

- **One compile, one text.** The files of all source modules sit one after the other in one reserve of memory, each with 64 zero bytes after it. Tokens and nodes of all files share their arrays, so a token or a node has one index in the whole compile, and a diagnostic finds its file from the offset.
- **The order is the order of the first import.** The root is the module 0. Each module loads its files in the order of their names, then the modules that they import that are not loaded yet. The system order of a folder is never used: the output does not depend on the file system.
- **A path is relative to the importing source module**, or starts with a collection: `"collection:path"`. `base:intrinsics` is a part of the compiler, with no folder. The folder of a module has one normalized text, so two imports of one folder from two places give one module.
- **The first import assigns the output path.** The loader looks up the normalized source path before computing the output path. When both paths resolve from the same base, the output reuses the normalized source path in the program arena. Collection prefixes and custom output bases keep their own resolution.
- **Path normalization owns its result.** A plain path needs only a copy into the requested arena. Paths with dots, backslashes, or repeated or trailing separators use the component rules, which preserve the drive and UNC prefixes.
- **The collections.** `--collection name=folder` names a folder for the build file and its workspaces; the last one of a name wins. `base:` is a part of the compiler (`base:intrinsics`, `base:compiler`, `base:target`, `base:runtime`). `std:` is the library of the language, the folder `library` of the compiler: `FORMULA_ROOT/library` when the environment names `FORMULA_ROOT`, as `ODIN_ROOT` in Odin, or else `<root>/library` for a compiler built into `<root>/build/<name>/formula`. So a build program writes `#import "std:binary/elf"`, not a path that climbs folders.
- **`#collection name "folder"`** in a file of the root source module names a collection of the whole compile, from the folder of that file: the imported modules use it too, as the collections of Odin are of the whole build (the files of modus import `modus:` and expect the build to name it). Only the root names collections: it loads before any import, so the collections never depend on the order of the loads, and a `#collection` in another module is an error. Two folders for one name in the root are an error. It is a default, as the value of `#config`: `--collection` of the same name replaces it, so a build points at another tree with no change of the source.
- **The name of an import** is its own (`s :: #import "..."`) or the last part of its path (`#import "..."`). It is in scope in its file only; the declarations of a source module are in scope in all of its files.
- **All files of a folder name one module.** A file that names another is a fault of the source. The error names both modules and the other file. When one of the two files is `build.fm`, the error gives the command that runs it, `formula build <folder>/build.fm`; `formula run` on a build program, which has no `main`, gives the same command.
- **A project keeps its build program at its root and its program in `src/`.** The root holds `build.fm` (`#module build`) and the assets that this file reads with `#load`, such as the icons of `examples/windows_system`. The program is the source module `src/`, and each source module that it imports is a subfolder of `src/`, such as `examples/visualiser/src/ui`. So `formula build <project>/build.fm` builds the project, and `formula run <project>/src` and `formula check <project>/src` read the program as one module. A root folder named `src` gives its output the name of the folder that holds it: `formula build examples/hello/src` writes `hello`, as Cargo names a binary after its package, not after `src`. A build program that is itself the program, as in `examples/visualiser`, keeps its parts in the subfolders of `src/`. The form is that of Zig (`build.zig` and `src/`) and of Cargo (`Cargo.toml` and `src/`). Go's `//go:build ignore` and the convention of Odin, which keep a second program in the folder of a module under a mark that every tool must know and skip, were refused: the mark hides a second module inside the folder of a module.

## The sources that a project does not own

Decided on 2026-12-10 and not implemented: [vendor.md](vendor.md) replaces this section with the inputs of a project (`lexicon.lex`, `pins.lex`, `vendor/`, `formula vendor`). This section says what the compiler does today.

One mechanism: the pin of modus. A project names each source module that it does not own by a pin with the fields of a pin of `pins.lex`: the address, the commit, and the tree hash of modus.

- **In modus**, the source modules come as inputs of a lexicon (`lexicon.lex`, `pins.lex`; `src/md/features/lexicon_inputs.md` of modus). The recipe gives the build program each one as a tree by its hash. formula adds no second description of a source.
- **Outside modus** (a Linux tool in formula), the project commits a copy of the source, and its `pins.lex` holds the pin of that copy, in the same form. The build program checks that the tree hash of the copy equals the hash of the pin, and refuses the build on a difference, with the path of the copy.
- **One reader of pins.** The compiler reads the canonical Lex pin record (`pins.lex`): each pin entry requires `address` (HTTPS URL), `commit` (40 lowercase hexadecimal digits), and `tree` (`blake3:<64 lowercase hexadecimal digits>`), and accepts the optional Modus fields `branch`, `nix_archive_hash`, `signature`, and `version`. Unknown fields, duplicate names, malformed literals, and zero hashes are refused with a diagnostic that names the file, line, column, pin, or field.
- **One tree hash.** A copy and a lexicon input of the same commit have one hash, because both use the canonical `MODTREEC` v3 tree hash of modus, which `std:hash/tree` computes (`blake3.derive_key("modus tree v2", ...)` over UTF-8-sorted entries of `Object = 1`, `Tree = 2`, and `Part = 3` nodes cut at 4096 entries and 64 parts). Symbolic links and non-regular entries are refused with the path of the entry; file permissions and timestamps are excluded.
- **Verification in the compiler and build programs.**
  - `--pins <pins.lex>` activates pin verification for `build`, `check`, `run`, `test`, `code`, `ir`, `docs`, and `measure`. Before compiling any module imported from an external collection (`--collection` or `#collection`, excluding built-in `base`, `std`, and `tests`), the loader verifies that the collection name exists in `pins.lex` and that the canonical tree hash of the collection folder equals `pin.tree`. A missing pin or hash mismatch stops the build with a diagnostic naming the collection, folder path, expected hash, and actual hash.
  - `formula pins hash <folder>` prints the canonical `blake3:<64 hex>` tree hash of `<folder>`.
  - `formula pins check <pins.lex> [--collection <name>=<folder> ...]` validates that `<pins.lex>` is in byte-for-byte canonical Modus form and verifies every mapped collection folder against its pin.
  - A build program gives each workspace its import mappings in `Workspace_Options.collections`. Child workspaces inherit the collections of the parent compiler.
  - When `--cache` is active alongside `--pins`, the cache manifest records `pins.lex` and every verified collection tree hash and re-verifies them before accepting a warm hit, so tampering with any file in a pinned tree never returns a stale cached artifact.
- **The build reads no network.** An update is a new pin, and the copy when there is one: the diff shows each changed line to a reader.

## The cache of modules

A module is a function of its key. The cache keeps modules by key, so a build that finds the key of an output does not build it again.

**The key** is the BLAKE3 hash of:

1. each source file of the root and of each source module that it includes, with its path, in the order of the paths;
2. the source of the build program;
3. the identity of the compiler, the hash of its executable ("The identity of the compiler", below);
4. the options of the workspace (mode, target features);
5. the hash of each module that it imports.

**The inputs of compile-time code** are not known before the compile: a `#run` can `#load` an input. So a cache entry holds the list of the inputs that the build of the module read, with their hashes. A hit needs the key and the hash of each input of that list.

**A checked lookup can recover an older output.** If the latest manifest misses for a program with `#load`, check the program before looking up its content key. An object key records the paths, bytes and count of all resources read by the end of generation. A strict subset has a different key, except for a hash collision. If the keys match, the same source, options and observed inputs give the same deterministic reads. A failed resource read breaks this argument: the file can become readable later, and `compiles` can hide the failure. The checker records such failures and the compiler does not cache those builds. The loader reads vendor pins. The cache verifies the trees of used vendored collections only when it finds an object to restore. On a miss, reuse the key if generation adds no input. The checked lookup keeps diagnostics and does not run in verify mode.

**The diagnostic policy** is part of the key for each source file that the checker analyzes, including imported files. The manifest marks these paths so the warm lookup resolves only their policies. The post-load lookup uses the same ownership marks as the checker. Both lookups share one EditorConfig cache with the checker, so it checks the policy that the key names. A new, changed or deleted configuration that changes the policy changes the key, even when the source bytes stay the same. A configuration change that leaves the policy unchanged keeps the same key.

**Cache publication reuses the ELF writer's buffer.** After a successful write, the cache can use the bytes already in the build arena. This avoids reading and allocating the entire executable again. Other output formats still read the file. Verify mode always reads the output file so it compares the bytes on disk. The cache excludes executables produced by the system linker because the key does not cover its libraries.

- **Where the cache is.** On modus, the realisations of the recipes: the same mechanism, so formula adds no second store. On a Linux host, one folder for each user, which the build program names (`~/.cache/formula` by default). Two projects share each module that they build from the same key: a hit is exact, so the sharing is safe.
- **A hit skips the work of the output.** If each output of a workspace hits, the compile reads and hashes the source and does nothing else.
  The analyzer driver imports the compiler. A warm hit still reads every source byte.
  Process four consecutive 16-byte blocks per iteration. Keep the same block order
  and tail so the content key stays identical at every length.
- **This is not incremental compilation**, which [../infrastructure/compiler_architecture.md](../infrastructure/compiler_architecture.md) refuses. Incremental compilation keeps results of declarations and invalidates them on a change: a fault of the invalidation gives a wrong build. A key names everything that the output depends on, so a hit is exact by construction, and nothing is invalidated.

**The identity of the compiler** is the hash of the bytes of the executable that runs. Two builds of one source can give other code (a fault of the compiler that built it), so a key of the source of the compiler would name two behaviours with one identity.

- **The compiler hashes its executable once, not at each build.** Reading and hashing its 6.7 MB cost 11 M instructions at each build with `-o`, more than the rest of the build of a small program. The compiler keeps the identity in the cache folder, in a record named by the file status of the executable: the device, the inode, the size, the time of modification and the time of change (`ctime`). On Windows the status is the serial number of the volume, the index of the file, the size, the time of the last write and the time of change.
- **The time of change makes a status name one content.** A program can set the time of modification: nix gives each file of its store the time 1, and a collected store path frees its inode for the next file. Only the kernel sets the time of change: at each write, at each new link, and when it creates the file. So a new executable at a reused inode, or an executable rewritten in place with its size and its old time of modification, has another status.
- **A status names one content only when it is older than the clock of the times of files.** Two writes in one tick of that clock (a tick of the kernel, 1 s on some file systems) give one time. So the compiler writes a record only when both times of the executable are 2 s older than the start of its read, and only when the status after the read is the status before it. An executable newer than that is hashed at each build until it is 2 s old.
- **On Linux the compiler reads the file that runs** (`/proc/self/exe`), not its path: an executable renamed over the path while the old one runs does not give its identity to the outputs of the old code.
- **On another system the compiler has no identity** (`src/commands/compiler_identity_other.fm`): Modus gives a program no file of its own executable, so a compiler that runs there caches nothing. The cache of modus is the realisations of its recipes.
- **A limit:** the times come from the clock of the machine that writes the file. A clock set back by more than 2 s, or the server of a network file system with a clock behind, can give an old status to a new content.

**No cache work for a program that cannot be cached.** A program with `#run` is never stored: its output is what its code does at compile time. So the compiler computes the identity and the keys only where they serve:

- **The name of a manifest is the key of the invocation**: the options without the identity of the compiler, the folder and the root. The manifest holds the key of the options with the identity, which a warm hit must match. So a build reads the identity only when its invocation has a manifest.
- **After the load, the sources decide.** A program with `#run` (the flag of each file that its lexer sets, then its tokens) gets no key and no lookup. If its invocation has a manifest, which it wrote before it had a `#run`, the compiler deletes it, so the next build reads none.
**The test that breaks it**: build a root whose `#run` reads the input `table.bin`. Then change only `table.bin`: the cache must miss. Change one file of an included source module: miss. Change the compiler: miss, also when the new executable takes the inode, the size and the time of modification of the old one (`tests/build_cache.fm`). Change nothing: hit, and the option `--cache verify` builds the module again and finds the same bytes.

### The procedure snapshot

When the output misses, the Linux amd64 release backend can reuse complete machine code for a bounded, single-block scalar procedure. It computes the key from the current lowered procedure before each lookup. A missing key follows the normal code generation path.

Each eligible direct call names an internal, checked Formula procedure that explicitly forbids inlining. The caller and target use the canonical Linux ABI with only built-in 64-bit integer arguments and one result. Calls with flags, context, contracts, specializations, foreign targets or recursion to the caller are outside this subset. The inliner refuses the target before reading its body. The other passes use the call operands and signature, so changing only the target body does not invalidate the caller.

The key includes each call's argument values, signature and order. Each call site has its own local slot, even when several sites call the same target. Only a matching sequence of direct relative call patches is saved. The payload stores each patch offset relative to the body, in slot order. On a hit, the backend checks the offsets against the code, binds each slot to its current target and adds the patches to the regular merge.

An invocation keeps one bounded snapshot. Keep a valid snapshot when all eligible results hit. Also keep it when at least 16 eligible results hit and misses account for at most 1/16 of eligible result bytes. Count the record and machine code for each result before applying the snapshot's file and record count limits. This avoids publishing after small edits at the cost of compiling the changed procedures again on later output misses. Otherwise publish a bounded replacement atomically when there are eligible results.

The version 3 writer sorts fixed-size records by key. Each payload contains the code followed by its patch offsets. A leaf has zero patch offsets. The reader checks the version, size, checksum, record order and payload spans. Binary search uses the records in the file buffer, with no separate index allocation or code copy.

## Refused forms

- **A key of the source of the source module only.** The same source with another compiler, other options, another included source module or another input of `#load` gives another module. A key that misses one of them gives a wrong module from the cache.
- **A second description of an outside source** (a file `origin.fm` beside the lexicons of modus). Two mechanisms for one concept drift apart.
- **A package manager with a registry and a solver of versions.** The build then depends on the network and on the state of the registry.
- **The imported module as the default.** It stops inlining and polymorphism at each border, so the code of the system loses speed for no gain.
- **A cache keyed by the times of the files.** A time says nothing on the content. The record of the identity of the compiler names by a status a hash that it took from the content, under the rules of "The identity of the compiler".
- **An identity keyed by the device, the inode, the size and the time of modification**, the default of ccache. With nix, a new compiler of the same size at a reused inode would take the identity of the old one, and the cache would give the outputs of the old compiler.
- **An identity written into the executable by the compiler that builds it** (the hash of the other bytes, in a reserved constant). It costs nothing when the compiler runs and needs no clock, but each writer of executables (ELF, PE32+, module, object file) must reserve and fill it, and a linker that the compiler does not run cannot.
- **A mark in the manifest of an invocation that cannot be cached.** A mark that outlives a change of the program stops the cache of that invocation, and to check it costs the hash of each file. The flags of the sources decide after the load for the cost of a pass over the files.- **A cache folder for each project.** Two projects build the same module twice, with no gain in safety: the key is exact.

## The tags of a file

- **`#+build` as in Odin.** Lines `#+build` before `#module` choose whether a file is a part of the compile: the alternatives apart by `,`, the words of one all hold, `!` denies a word. A word is the system of `base:target` in lower case (`linux`, `modus`, `freestanding`) or the processor (`amd64`). Any other word, such as `&&`, is an error of the loader at the word. A file whose tag does not hold is not parsed: it may hold code of another target. The translated code of modus keeps its tags unchanged.
- **The name of a file** can end with a system, a processor or both, in that order, as in Odin: `foo_linux.fm`, `foo_wasm64p32.fm`, `foo_linux_amd64.fm` are a part of the compile of that target only when scanning a module folder; each tag of a name must hold. Another pair (`foo_amd64_linux.fm`, `foo_linux_windows.fm`) is an error of the loader at the file. `_unix` and `_other` are names: such a file carries its own `#+build` line. A test file ends with `_test`, then the same tags (`foo_test_linux_amd64.fm`). An explicitly named single `.fm` file (`formula build`, `formula run`, `formula test`, or a single-file `workspace_compile`) is always compiled regardless of its filename suffix ([../infrastructure/backends.md](../infrastructure/backends.md), "File names and build tags").
- **`#+private` and other tags** are read and change nothing yet.

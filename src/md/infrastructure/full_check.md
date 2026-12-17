# The full check

A full check runs `nix flake check` and `modustool screenshots`. The flake checks boot with `boot-run`. The `machine-console` check runs the console and an isolated release HTTPS download. The host runs the desktop once for pictures because the flake has no desktop capture output.

The screenshot command uses the desktop test itself. It waits for the compositor to present the newly focused application before requesting a PNG over QMP. It checks each PNG with Formula and keeps it in a new dated devlog directory. A screen capture cannot replace the application's own test of its first frame.

The following sections record the earlier `boot-test` design and its reasons. Its derivations and measure passes are not part of the current flake.

## Purpose

- Prove that the system builds from the tracked files alone, that every host test and every check of the sources passes, that every machine of the test passes, and that a second build gives the same bytes.
- Give the pictures of the documents, the logs that the measure record reads, and the measure runs of the record.

## Constraints

- The flake check must prove everything alone, in its sandbox. Locally, `nix flake check` builds `pre-commit`, `static`, and `boot-test`. Both the check workflow and the secret-free check phase of the release workflow build those exact same flake derivations across parallel runners so 4-vCPU hosted runners do not starve over a 3-hour serial run.
- A rate is measured on the host, with no other machine ([`docs/TOOLS.md`](../../../docs/TOOLS.md), "A check by count, a measure by time").
- The pictures and the record go into the work tree of the developer, which the sandbox cannot write.

## The chosen form

**The machine test runs once, in the check `boot-test` of the flake.** The check is the join of several derivations, so that Nix runs again only what a change reaches (below, "The derivations of the check"). Its output in the store holds `logs/` (the logs of the machines, `test_times_<part>.txt` for each test part, `reproducible_build.txt`, `checks_passed.txt`) and `screenshots/` (the pictures of the test).

**`modustool screenshots` takes that output.** It prints how many test parts Nix takes from the store, then runs `nix build .#checks.x86_64-linux.boot-test --out-link build/flake_check --max-jobs <count>`. When `nix flake check` passed on the same tree, Nix takes the output from the store and runs nothing; else this build is the check, with the same proof, and it runs only the derivations whose inputs changed. Then the command:

1. copies the pictures and the logs into `build/`, as new files (the files of the store are read-only), after the time of the start of the run, so the measure record reads them as logs of this run;
2. adds the count of the checks of the flake (`checks_passed.txt`) to its own count;
3. copies the pictures to `docs/screenshots` and to a new folder of the development log;
4. builds the volume of the measure runs on the host, runs the measure runs, and writes the measure record.

**The source of the check holds no byte that `screenshots` writes.** `screenshots` writes the pictures of `docs/screenshots` (the bar shows a clock: each run gives new bytes), the measure record (`docs/measures/measures.txt`) and the development log, outside the repository. The sources of the derivations of `boot-test` hold no file of `docs/measures`, and of `docs/screenshots` only the names of the PNG files: `hostChecks` writes a PNG of one pixel under each name. The checks of the README, the news and the pages of the site read which pictures exist and that each is a PNG with a size, not the bytes of the picture. An empty file is refused: the site renders the text of a picture that is no PNG, and its test fails. So the source is the same before and after `screenshots`, and the order of the two commands does not matter: the second one finds the output of the first in the store. A run of the test that saves a picture with a new name gives a new source after its copy; that is a change of the test, which a new check must prove.

## The derivations of the check

The machine test takes most of the time of a full check: 12 to 25 minutes on a host of 16 processors, for every change, also a change of a document. Its test parts share nothing ([machine_test_parts.md](machine_test_parts.md)), so each can be a derivation of its own, which Nix takes from the store when its inputs did not change.

**The rule.** The input of a test part is what its result depends on, and nothing more: the binary of the tool of that part, the bytes of the build that its machines boot and read, the system sources that a part reads at its run, the firmware, QEMU and the other programs of the host. A change of a document or of a host test reaches none of them, so it runs no machine again.

**The derivations**, in the order of their dependencies:

1. `modustoolBinary`: the whole tool, from its sources that are not tests ([repository_layout.md](repository_layout.md), the tool built once). `systemBuild`, `hostChecks` and `boot-test` run it.
2. `modustool-part-<part>`, one for each part: the binary of the tool of that part, from the core of the tool and the scenario files of that part alone (below, "A binary of the tool for each part").
3. `systemBuild`: a whole build of the system (`modustool-repro-runner system-build $out`), which copies the test inputs (`docs/glossary/project.md`) into `$out/test_inputs`, writes the BLAKE3 hash of each build output into `$out/repro_hashes.txt`, and writes the Nix hash of `$out/test_inputs`. Its source is `systemBuildSrc`: only `src/` (without `src/md` and without host test files), `resources/`, and Markdown files under `docs/` for `manual_pages`, built by `reproToolBinary`. Changes to `flake.nix`, `README.md`, `CHANGELOG.md`, `changelog.d/`, `news/`, `ROADMAP.md`, `AGENTS.md`, intent files, host tests, or unrelated tool packages (`site`, `cache_server`, `fuzz`, machine scenarios) do not rebuild `systemBuild`. A lightweight `testPartsManifest` derivation writes `test_parts.json` from the core tool binary so `testPartNames` never depends on `systemBuild`.
4. `testInputs`: a fixed-output derivation that copies the folder of `systemBuild`. Its expected hash is the hash file of `systemBuild`, which the flake reads at its evaluation (an import from a derivation). Nix names a fixed-output derivation by its hash alone, and a derivation that depends on it depends on that hash, not on how it was made. So two trees whose builds give the same bytes give one `testInputs`, whatever the change of their sources.
5. `bootSnapshot`: captures a usable-boot QMP VM snapshot (`modustool boot-snapshot $out from <testInputs>`) using the core-only binary `modustool-boot-snapshot`, so edits to scenario files never invalidate the snapshot.
6. One part derivation for each test part, `machine-test-<part>`: it depends on the binary of the tool of its part, `testInputs`, the system sources with no test file and no intent file (`src`, `resources`), and the programs of the host. Each of the 10 `main_*` shard derivations restores `bootSnapshot` (`modustool test <part> from <testInputs> snapshot <bootSnapshot>`); every other part runs `modustool test <part> from <testInputs>`, with no build. Its output holds its logs, its pictures and the count of its checks.
7. `hostChecks`: a join derivation over independently cached host-check sub-derivations so edits to docs, news, roadmap, site, cache server, or film scenarios do not re-run system unit tests, fuzz shards, or the reproducible second build:
   - `staticChecks` (`modus-static-checks`): `modustool check static` — `odin check -vet`, library imports, `wasm64p32` kernel check, rule checks, and every source and document check (~2–5 s; also exposed as `checks.x86_64-linux.static` so static faults fail immediately).
   - `systemUnitTests` (`modus-system-host-tests`): `modustool-repro-runner host-tests-system` on `src/` and `resources/` alone (without `src/md`, docs, news, roadmap, or tool packages).
   - `toolUnitTests` (`modus-tool-host-tests`): `modustool check host_tests tool` (`tools/modustool/*` folders and browser machine Node tests).
   - `fuzzChecks` (`modus-fuzz-1`..`modus-fuzz-4`): four strided shards (`index % 4 == shard - 1`) built and run through the narrow `modustool-fuzz-runner` entrypoint so unrelated tool packages and documents never invalidate fuzzing.
   - `reproducibleCheck` (`modus-reproducible-build`): `modustool-repro-runner reproducible-build <systemBuild>/repro_hashes.txt` on `systemBuildSrc`: builds all modules and the main boot volume once in a second independent Nix sandbox, checks the debug objects, verifies every module, LLVM IR, object, debug object, pointer theme, and boot program matches `<systemBuild>/repro_hashes.txt` byte for byte, and checks that stripping debug information changes zero code bytes.
   - `scenarioWaitsCheck` (`modus-scenario-waits`): `modustool fact_waits from <testInputs>` against the pre-built module catalog.
   `hostChecks` merges their `logs/*.txt` and sums `checks_passed.txt`, keeping the interface expected by `boot-test`, `test_join`, `screenshots`, `part_cache`, and `failed_parts`.
8. `boot-test`: `modustool test_join` joins the outputs of `hostChecks` and of each part derivation in the layout that `screenshots` reads. Its `passthru` also exposes `systemBuild`, `bootSnapshot`, `hostChecks`, and four strided `machineShards` (`shard1`..`shard4`, selecting `index % 4 == shard - 1` over the longest-first `testPartNames` list, the same striding used by `fuzzChecks`). The GitHub check workflow (`.github/workflows/ci.yml`) holds no sharding logic of its own: it runs `static` (`pre-commit` and `static`), `system_build` (`systemBuild` at `--max-jobs 1`), and `host_tests` (`systemUnitTests`, `toolUnitTests`, and `fuzz1`..`fuzz4` at `--max-jobs 1`) in parallel, then `reproducible` (`reproducibleCheck` and `hostChecks` at `--max-jobs 1`) in parallel with the four `machines` shards (`shard1`..`shard4`). Keeping one heavy compilation per 16 GB runner prevents OOM kills when a commit invalidates `systemBuild`. The cache is the public Nix binary cache `https://cache.froment.software` (niks3, its objects in S3 storage): each secret-free job pushes each derivation that it builds with the OIDC token of the job, so a shard substitutes `systemBuild` and `bootSnapshot` from it, and a developer downloads the LLVM, the Odin, the QEMU and the OVMF of the flake with no compile. The cache of GitHub Actions is refused: only the workflows of the repository read it, so a developer and `nix run` still compile the toolchain. The workflow `nix-cache.yml` builds `packages.x86_64-linux.default` and `try` at each push to `master`. `flake.nix` also exposes `apps.x86_64-linux.try` to boot the latest signed release image using only stock cached Nixpkgs packages.

**What a part reads of the build.** Past its boot volumes, a part reads files of each module: the engine of a machine reads the module files and the debug objects, and the part `host_modules` also reads the sources of each compile and the fact keys that it found. Each kind of such a file is a member of `Build_File_Kind`; a part declares the kinds that its own procedures read (`reads` of its row), and the engine adds its own. `test_inputs` refuses, in the whole build and before any machine of any part starts, a part that declares a kind that the test inputs drop, or whose file of a module the inputs lack; `test <part> from` refuses the same before its first machine. A host test reads the sources of the tool: each procedure of a row that names a file of a kind must be of a declared kind, and each procedure that names a dropped kind (the linked file, the list of the compiler, a build record) must be a step of the build or of `check`, in a list that names each one.

Two readers of dropped files were on the path of a part, and each got the form that its fact asks for:

- **The sources of a compile.** The log facts of a module and the check of the declarations of its imports read the sources that the compiler read. They read them from the list of the compiler, which names its libraries in the store. The compile step now writes `sources.list` beside it: the Odin sources of the repository alone, by their path from its root, sorted. The build and the test of the descriptions read that one list, so the build and the part share one reader, and the test inputs keep it. The list of the fact keys that the compile found has the name `reached_facts.list`, as a list and not a log.
- **The debug objects against the linked files.** The test reads the symbols of the linked file of `fault`, which holds the debug information of the compiler with its paths in the store. A stripped copy in the test inputs would be one more output made for one test; a build of `fault` in the part would build a module again in a test of the build. The test checks the build itself, so it runs where the build is: `check` runs it after its build, in both forms, and it left the part `host_modules`.

**The list of the parts comes from the tool.** `testPartsManifest` writes `test_parts.json` from the core tool binary, and the flake makes one part derivation for each name without depending on `systemBuild`. `test_join` refuses a join that lacks a part of the table, or that has a part twice, so `boot-test` holds the whole test or fails.

**Parallelism.** Nix runs the part derivations at once, up to its `max-jobs`, in place of the pool of the tool: a part derivation runs one part, on the thread of the command. Each machine has `MACHINE_PROCESSOR_COUNT` processors and `MACHINE_MEMORY_MIB` of memory, and a part runs its machines one after the other, so a part holds that many processors and that much memory. `screenshots` passes `--max-jobs` with the bound of the pool of `modustool test` ([machine_test_parts.md](machine_test_parts.md), "The chosen form", the pool):

```
max-jobs = max(1, min(parts, processors / MACHINE_PROCESSOR_COUNT,
                     (MemAvailable - HOST_MEMORY_MARGIN_MIB) / largest part))
```

`MemAvailable` is read from `/proc/meminfo` when `screenshots` starts, before Nix starts any part. The bound by memory has its reason in one failed run of the check: Nix ran about sixteen machines of 1 GiB at once on a host of 16 processors and 32 GB, the host swapped, and a machine got no processor for two minutes, so its step failed at its bound with no fault of the system. A count above the bound by processors runs slower, never wrong: no test depends on the speed of the host. A count above the bound by memory is wrong in a way that no bound of a hang can absorb, because a swapped machine can stand still for longer than any bound. A developer who runs `nix flake check` passes the same bound to `--max-jobs`; the line that `screenshots` prints gives its two parts.

**Every failed part in one run.** The build of the check goes on past a failed part (`--keep-going`), and `failed_parts` names each failed part with its first failed step and its whole build log ([scenario_fault_loop.md](scenario_fault_loop.md), "A full check that names every failed part").

**The measure.** Before it builds the check, `screenshots` reads the output path of each part derivation (`partOutputs` of `boot-test`) and asks Nix which of them are in the store. It prints how many parts Nix takes from the store and how many run. It is a count, never a condition.

**The proof of the cache.** `modustool part_cache` copies the tracked files into four trees: one with no change, one with a line more in an intent file, one with a line more in a host test of the tool, and one with a line more in the scenario file of the part `debugger`. It evaluates the derivations of each tree. It requires the same `systemBuild` derivation and the same derivation for each test part in the first three trees; in the tree of the scenario, the same `systemBuild`, another derivation for `debugger`, and the same one for each other part. It requires another `hostChecks` derivation in each changed tree, so the change reached the check and cannot pass unnoticed. It compares derivation paths, never a time, and builds zero extra copies of `systemBuild`. A host test checks that the manifest names the scenario file of the proof for `debugger` alone.

### A binary of the tool for each part

The scenario of a part is code of the tool. With one binary of the tool for every part, a change of one scenario gave a new binary, so a new input of every part derivation, and every part ran again: a developer who works on one scenario waited for the whole machine test.

**The core and the files of a part.** The package `machine` of the tool has two kinds of files. The scenario files of a part hold its steps and its run procedure. The core is every other source of the tool: the engine of a machine, the table of the parts, the commands. The manifest `tools/modustool/machine/test_part_files.json` maps the name of each part to the names of its scenario files in that folder. A file that no part names is of the core. One file can be of two parts: the two IOMMU parts share one scenario file.

**The run comes from the files of the part.** The rows of the table stay in the core, with no procedure of a scenario. Each scenario file that holds the run procedure of a part registers it in its row when the process starts ([machine_test_parts.md](machine_test_parts.md), "The chosen form"). So the core compiles with no scenario file, and the core with the files of one part compiles to a binary that runs that part. Four parts have their run in the core and no file: `shortage` and `operation_sequences`, whose scenarios a command of the tool runs too (`measure shortage`, `fuzz replay operations`), and `outside_module` and `host_modules`, which start no machine and call the build. Their binary is the core alone.

**The flake.** It reads the manifest at its evaluation, with no import from a derivation. `modustool-part-<part>` is the tool built from the sources of the whole tool, less every scenario file that the manifest names, plus the files of that part. `machine-test-<part>` takes the binary of its part in place of the whole tool. A part of the table that the manifest lacks stops the evaluation with its name. `partToolDerivations` of `boot-test` gives the derivation of the binary of each part; its evaluation builds nothing.

**The checks.**

- The compile of each binary of a part, in the flake, proves that the core and the files of that part compile alone. A file of the core that names a procedure of a scenario stops the compile of every part that lacks that file.
- A host test reads the manifest and the sources of the folder. It refuses a part of the table that the manifest lacks, a name that is no part, a file name that is no source of the folder (a path, a host test, another kind of file), a file that a part names twice, and a run that no file or two files register. It also refuses a file of some parts that registers a part that does not name it, a part with files whose run the core registers, and a part with no file whose run a scenario file registers.
- A binary of one part refuses `test` of another part, and the whole test, with the names of the parts that it lacks: it holds no run of them.

**The measure.** One binary of a part compiles in 1.6 s (the total of `-show-timings`), 3.5 s for `nix build` of its derivation, on a host of 16 processors. A change of the core builds 34 binaries again: the whole tool and one for each part. A change of one scenario builds two: the whole tool and the binary of that part.

**Refused forms.**

- **One package for each part.** The scenarios use the procedures of the engine that are private to the package `machine`; a package for each part would make all of them public, and move half of the tool for one rule of the flake.
- **The list of the files of each part from a build of the tool**, an import from a derivation. The evaluation would build the tool before it can name the binary of any part, and the list would be a second output of the tool beside the table. The manifest is a file of the sources that the flake reads directly.
- **A naming rule for the scenario files in place of a manifest.** The files of a part have names of their subject (`power_loss.odin`, `dropped_write.odin`), and one file can be of two parts. A rule of names would rename the files, and would still not say which parts share a file.
- **The rows of the table in the files of the parts.** The core reads the volumes of every part ([machine_test_parts.md](machine_test_parts.md), "Refused forms").
- **The whole tool in the part derivations, and a filter of the scenarios at run time.** The input of the derivation would still be the whole binary, which changes with each scenario.

### Refused forms of the derivations

- **One derivation for the whole test.** That was the form before: a change of a document ran every machine again, because the source of the check holds the documents.
- **The source tree as the input of a part.** The build reads the guides (the pages of the manual), so a tree is a coarse key: most changes of a guide give the same bytes of the build. The hash of the bytes is the honest key.
- **A cache of the tool of its own, outside Nix.** It would be a second rule of what a result depends on, beside the one of Nix, and the check workflow, which builds only the derivations of the flake, would not use it.
- **Content-addressed derivations of Nix.** They give the same effect with no import from a derivation, but they are an experimental feature that each host and the check workflow must turn on.
- **One fixed-output derivation for each part, of its boot volumes only.** A change of a module changes the main volume and the module files, which nearly every part reads: the parts would differ in their inputs in name only. One folder for all parts is simpler for the same effect.
- **The build in each part derivation.** Each part would build the whole system again: about thirty builds in place of one.
- **The list of the compiler with the paths of the store cut out, written by `test_inputs`.** The build and the part would read two files for one fact, and a reader of the build would never meet the file that the part reads.
- **A part that finds a missing file at its first read.** The part derivation then fails after its machines ran, with a cause far from the input; the check before any machine names the part and the file.
- **The pictures and logs joined by the shell of the flake.** The refusal of a part that lacks, of a part twice and of two parts that save one picture is logic, which a host test of the tool checks.

### Subtle points of the derivations

- The evaluation of the flake builds `systemBuild`, because it reads its hash file: `nix flake check`, `nix flake show` and `nix eval` of a part run a whole build first. A host that forbids an import from a derivation cannot evaluate the check.
- A fixed-output derivation must hold no path of the store. The test inputs hold no LLVM IR, no object, no linked file, no build record and no log: these name the compiler in the store, or the time and the sources of one build. A new kind of output that names a path of the store makes `testInputs` fail with the name of the path.
- The bytes of a build that holds a signature or a variable store with a time are not the same twice. Such a file in the test inputs makes `testInputs` new at each build: the parts run again, with no fault. The measure shows it as parts that run after a change of a document.
- The binary of the tool of a part is one input of that part. A change of the core of the tool changes the binary of each part, so every part runs again; a change of the scenario of one part changes the binary of that part only. A change of a scenario also changes the whole tool, which `systemBuild` runs: the whole build runs again, and the test inputs keep their hash when its bytes stay the same.
- A file of the core that only one part needs (a constant of its log, a helper) belongs to the files of that part. When a second part needs it, it moves to the core, and a change of it then runs every part again.
- The sources of `src` and `resources` are inputs of every part, because a part reads some of them at its run (the source of `fault` for the lines of a stack trace, the examples of a module outside the sources). So a change of a comment of a module runs every part again, even when the bytes of the build stay. A list of the sources that each part reads would narrow it; the parts name no such list today.
- The guides are inputs of the build, for the pages of the manual. A change of a guide whose pages a module names changes the boot image, and every part runs again; a change of another guide does not.
- In a part derivation, the boot volumes and the boot images are links to the store: QEMU reads each volume with `snapshot=on`, and no part writes one. Every other file of the test inputs is copied, so a part can write over it.

## The host tests at once

`modustool test` compiles the source for Linux. The system package binds kernel entry and thread record calls directly to host procedures that trap.

A module suite gets a `host_modules:` collection from the imports in its `module.lex`. The collection points to the same module sources, with test files removed. Host adapters use typed procedure references to the real exports. A missing catalog entry or a missing imported package stops the test. The native module still uses its declared import slots.

A suite whose first line is `// host-assembly: <repository path>` uses the runtime test link path. Formula and NASM emit separate objects. The static link refuses an unresolved symbol. The console uses the System V call routine from `enter.asm` to call a real export in the test. Calls to the host kernel entry and thread record still trap.

What changed: `modustool check` ran the `odin test` of each folder of `HOST_TEST_FOLDERS` one after the other. It now runs them at the same time, each in its own process.

**The pool.** The host tests use the pool of host processes of the parallel build of the modules (`build_host_processes_run`): one worker thread for each host process at once, each takes the next folder of the list, and after a failure no new host process starts while the host processes that run end. The count at once is one for each processor that the check counts on, at least one and no more than the folders: the processors of the host, or `NIX_BUILD_CORES` in the sandbox when it is fewer, as for the parts of the machine test. A host test is a compile, then a test program on its own threads: one host process for each processor keeps the processors busy with no more host processes than they run.

**The order.** The pool takes the folders in the order of the list, the longest first (the longest processing time first): `HOST_TEST_HEAVIEST_FOLDERS`, the packages of the tool whose compile and tests are the longest, leads it, and a host test checks that. A long folder that starts last runs alone at the end and makes the whole run longer; the many short folders fill the processors around the long ones. The report has the order of the list.

**The files of a folder.** Each folder writes only its own files, named by its path with `_` for each `/`: its test program `build/test_<name>`, its log `build/host_tests/<name>.txt`, and the temporary folder of its compiler, `build/host_tests/<name>`. The compiler names the object of an assembly file in its temporary folder by the name of the file and an address of its own memory. The two folders of the runtime assemble two different files of one name, `memory_for_host_tests.asm`, so with one temporary folder for all, two compilers at once could write one object, and a test would run the procedures of the other folder. A list in which two folders give one name is refused before any host process starts.

**The report.** For each folder that passed, one line with its time: `modustool: measure: the host tests of <folder>: <seconds> s`, then one line with the time of all on the clock. Each time is a measure, never a condition. For each folder that failed, its time, the path of its whole log, and its last 40 lines, where the summary of the test runner is. The count of the folders that did not start after a failure is one line. The kernel flag goes to the folders under `src/modulus` and to the tool only, as for their compile.

Refused forms:

- **A pool of its own for the host tests.** The pool of the build already keeps the output of each process, keeps the order of the commands, and stops after a failure; a second pool would be a second form of the same rule.
- **Each output on the terminal while it runs.** The outputs of several processes would mix line by line. The log of each folder is whole in its file, and the terminal gets the lines that a reader needs.
- **Every folder after a failure.** A check stops at its first failure, as the module build does; a developer runs the folder alone to see the rest.
- **One test program for all the folders.** A package of the library is compiled with its own flags, and the kernel parts must stay out of the library: one program would need the kernel flag everywhere.

## What the full check proves, before and after

Each fact that the two runs proved is proved by the one run of the flake: the build of the tracked files, the host tests, each machine, the second build. A part that Nix takes from the store was proved on the same bytes of the build and the same binary of the tool of its part, so its proof holds for the new tree. The measure runs stay on the host. The pictures were a fact of a run on the host; they are now a fact of the run in the sandbox, which is the same build of the same tree.

## Refused forms

- **`screenshots` as a superset of `check`, and a flake check that proves less.** The workflows run only the flake: a flake check that skips the machine test lets a release ship a system whose machines never ran.
- **Two runs, one in each command.** That was the form before: each run of the machine test and each pair of whole builds twice, for no fact that one run does not prove.
- **The measure runs in the sandbox.** The sandbox runs the machine test with several parts at once, and a rate under that load says little. The measure runs need a quiet host; the host of the developer is that host.
- **`screenshots` that reads `build/` of an earlier `modustool check` on the host.** Nothing would tie those files to the tree; the store path of the flake check is the hash of its inputs.
- **A rule of order, `nix flake check` first.** With the pictures in the source, `screenshots` after the check changes the source, and the next check runs every machine again; a rule that a developer must keep is weaker than a source that does not change.
- **Empty pictures in the repository.** The checks need the names only in the sandbox; the documents need the bytes.

## Repeated desktop workflows

A single boot cannot expose a leak across launches. The session check
repeats the same window workflows in one desktop. It measures the same
state each time: only the monitor remains open beside the console.
Its sample follows a complete round of grant replies. Compare live
processes, open handles, memory objects and available budget pages.
The first pass fills the loader caches. Later passes must not accumulate
resources. The test counts completed workflows, never elapsed seconds.

## Keyboard input in the window check

A QMP reply acknowledges injection, not consumption. A burst can reach
the next key while the guest still reads the previous one. The desktop,
screenshot and window checks have no pointer traffic. They enable only
the PS/2 read trace and wait for the translated make and break bytes
of each chord. This avoids
a fixed delay and does not record key values. The response check exercises
bursts separately and counts the resulting text.

## Subtle points

- The flake sees only the tracked files and the folders that `flake.nix` names. A new file must be added to git before the full check, or the check proves a tree without it.
- The pictures come from the boot image of the flake, which has the pointer theme of the system only ([release_image.md](release_image.md)): the pointer in the pictures is the pointer of a release.
- `build/flake_check` is a root of the garbage collector of Nix: the output of the last check stays in the store until the next one.
- The pictures come from the host that built the check. When Nix takes the output from a binary cache (a cache that the check workflow filled, for example), the pictures and the logs are those of that host: on a host with no SVM or no counters for the test machine, the pictures of `guest` and `kernel_events` show the form with no support. The measure runs stay of the host of `screenshots`. The measure record names the host of `screenshots`, not of the check.
- The output holds every picture of the test, so it is tens of megabytes. The test inputs hold every boot volume, of 64 MiB or more, so each new `testInputs` is a few gigabytes of the store until the collector of Nix removes it.
- The pictures and the logs of a part that Nix takes from the store are those of its earlier run. The pictures show a clock, so the time in a picture can be older than the commit of the measure record.

## State

Built: the output of the check, the command that takes it, the count of the checks, the measure runs on the host, the host tests at once with the time of each folder as a measure. The check runs the binary of the tool that the flake builds once for each change of its sources ([repository_layout.md](repository_layout.md), the tool built once). The check is the join of one derivation for each test part, of the host checks, and of the test inputs named by the hash of their bytes; `screenshots` prints how many parts Nix took from the store; `part_cache` proves that a change of a document or of a host test runs no part again, and that a change of the scenario of one part runs that part only. Each part derivation runs a binary of the tool that holds the core and the scenario files of its part alone. `screenshots` bounds the parts at once by the processors and by the available memory of the host. The build of the check goes on past a failed part, and `failed_parts` lists each one. `boot-test` also exposes `systemBuild`, `bootSnapshot`, `hostChecks`, and four strided `machineShards` (`shard1`..`shard4`) so `.github/workflows/ci.yml` builds the same derivations across parallel runners.

Left: the bound by memory for `nix flake check` when a developer runs it with no `--max-jobs`, which Nix then takes from its own configuration. The measures of the host checks of `modustool check` in the same time record as the machines.

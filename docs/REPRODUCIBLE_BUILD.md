# One source, one module: the build and the threads of the compiler

A module of this system is named by the hash of its bytes, so one source must give one module: the same bytes at each build. This document says how the build keeps that rule, how the tool proves it, and what was found when the compiler broke it.

**Why it matters.** A module is named by the hash of its bytes, and a system is a list of such hashes (`PROPERTIES.md`, "11. Reproducible system"). If one source can give two different modules, the hash names a build, not a source: a third party cannot build the system again and compare, and the signed list of the system (`TRUSTED_BOOT.md`) proves less. So a nondeterministic compiler is a fault of the system, found and closed here.

## Compare Formula on Linux and modus

Run `nix develop -c modustool machine formula --debug --jobs=2` from the repository root. The test starts one headless machine with 18 GiB of RAM. The job count applies to the host build. The native compiler builds one output at a time.

The host builds the console image and records the exact build programs, their inputs and the reference outputs. The test process reads those inputs from memory on modus. It runs each build program and checks the output name, size and BLAKE3 hash. A mismatch stops the comparison.

Read `build/tool/work/machine/formula/com1.log` for the file names. If a module byte differs, the log gives its offset and both values. Source paths matter: a runtime check can include the path of its source file.

The host prints elapsed milliseconds for each phase. The comparison process time includes the Linux compiler build, input collection and process build. The serial log gives microseconds for each native build and comparison. Module builds on the host can overlap. Use the wall time for the total.

Each Lex module recipe uses the compiler sources in `vendor/formula_compiler` and the standard library in `vendor/std`. Both pins select the same Formula commit. The host CLI and the native process compile `vendor/formula_compiler/driver` for modus. The process compares the resulting bytes before it builds the console. It loads the verified driver and calls `compile_module` to rebuild the driver from the same source table.

The process keeps the verified driver loaded. It calls that driver for each console module, the kernel object and the EFI program. Each build program must write exactly one output with the requested name.

The comparison process writes the verified volume to the scratch disk and flushes it. After shutdown the tool compares `build/tool/work/machine/formula/scratch_disk.img` with the Linux volume. A fresh machine boots that disk read-only. It must reach the console and shut down cleanly.

The comparison process uses the Lex recipe engine with a private memory store. It checks an empty cache, a local build and a cache hit after clearing the index. Changing the build mode must give a miss. The test compares the stored module with the first generation. It does not publish this local realisation.

The test compares `formula.module`, the console modules, `kernel_formula.o`, `processor.asm.o`, `kernel.module`, the signed console image and `BOOTX64.EFI`. Formula assembles `src/modulus/processor.asm` and links both objects directly into the kernel module. The host checks the relocated instructions with `llvm-objdump`.

The host supplies the public test key and signature. The process on modus verifies the signature against the description it builds from its own outputs. It then builds the signed image and embeds it in the EFI program. A second image runs the test process so the reference never contains itself. Both builders put the EFI file at `EFI/BOOT/BOOTX64.EFI` on a FAT32 volume. The test compares the entire volume, including unused sectors.

## Check the native bootstrap stages

Run `nix develop -c modustool machine stages --debug --jobs=2`.

The host decodes the text of `hex0` and signs an image with that module and the source texts. On modus, the recipe service runs each stage in a separate process. The test checks that `hex0`, `hex1` and `hex2` reproduce themselves. It builds M0 with `hex2` and uses M0 to expand `cc_amd64.M1`.

The test checks four BLAKE3 hashes against stage0-posix 1.9.1: upstream hex1, upstream M0, the expanded text and the linked ELF file. The machine never executes that ELF file.

M0 expands `src/bootstrap/proto/proto.M1`. The native linker combines that text with the stage header. The resulting `proto` module runs on modus. It compiles `bootstrap/bridge/os_linux.fm` and `bootstrap/bridge/core.fm` from the pinned Formula source.

The test reads the 366,325 bytes of `bridge.hex2` and checks their BLAKE3 hash against the host reference. This comparison checks the output of `proto`. The machine does not run the Linux bridge.

With the `#stage` directive, `proto` compiles the same bridge core into a relocatable body. The native `hex2` links the stage header, `src/bootstrap/bridge/bridge.hex2` and that body. The resulting module compiles the twelve seed sources on modus.

The test compares the BLAKE3 hash of all 1,668,153 bytes of `seed.hex2` with the host reference. This comparison uses the Linux adapter.

For the native build, bridge compiles `src/bootstrap/seed/stage.fm1` with the pinned compiler sources. The native linker adds `src/bootstrap/seed/seed.hex2`. This seed module reads the pinned Formula source files by relative path and compiles `src/bootstrap`.

The test checks the BLAKE3 hash of all 6,074,368 output bytes against the host build. The machine does not execute this Linux bootstrap binary. To reproduce the reference, run `bash bootstrap/linux/bootstrap.sh` in the pinned Formula tree. Hash `build/bootstrap/stages/bootstrap` with `b3sum`.

To build the native bootstrap compiler, `hex2` links the stage entry. Seed adds code, constants, globals and relocations. The resulting module compiles the Formula driver from a closed table of sources. The driver uses debug mode in both machine configurations.

To reproduce the driver reference on the host, run:

```sh
nix develop -c formula build vendor/formula_compiler/driver --target modus --threads 1 --cache never --collection std=vendor/std -o build/driver.module
```

The test checks all 4,022,272 bytes against the reference BLAKE3 hash. It requests eighteen outputs again with `Cache_Only`. An undefined label, an incomplete procedure and truncated archives for seed and bootstrap must leave no realisation.

## Build the desktop from hex0

Run `nix develop -c modustool machine native_desktop --debug --jobs=2 --timeout=240`. Four headless machines run in order:

1. The stages machine writes the verified Formula driver to `build/tool/work/machine/stages/scratch_disk.img`.
2. The producer compares the driver with the independent reference before loading it. It checks the compiler fixed point. It builds the first desktop disk. The host compares every byte with the reference disk.
3. The first desktop boots from that disk. It takes the resources and signature from its running image and writes a second disk. The host compares both disks byte for byte.
4. The second desktop boots from the new disk. Both desktops open Clock, Notes, Files and Doom. The test checks keyboard focus, the first game frame and clean shutdown.

Each build compiles 51 modules, the kernel and the EFI program. It copies the signed test module `formula_probe` from the running image. This module contains the build tools and sources. The host supplies the public key and test signature. The private key stays on the host.

Both builders compile the 84 C files of Doom with chibicc. The modus assembler links the units and supplies the C image and rebases. The host still builds chibicc with clang. No stage needs a Linux guest.

If the stages disk is available, run `nix develop -c modustool machine desktop_from_driver --debug --jobs=2 --timeout=240`. This checks the driver and runs the last three machines.

Read the logs under `build/tool/work/machine/native_desktop/`: `producer/com1.log` for the first build, `com1.log` for the rebuild and `second/com1.log` for the final boot.

## Check a module build on an empty cache

Run `nix develop -c modustool machine recipes --debug --jobs=2`. For the release build, replace `--debug` with `--release`.

The host packs the catalog and its source trees into the signed image. On modus, Lex evaluates the recipes for `calendar`, `agenda`, `math` and `drawing`. Debug builds use `outputs.catalog.modules`. Release builds use `outputs.catalog.release_modules`.

The `drawing` recipe sets `WRITTEN_SHAPING_COMPILED_IN`. The test also evaluates a variant of `math` with `calendar` as a child. Without the child, the build returns `Input_Absent`. With the child, the module matches the original byte for byte. The child adds no import slot.

The builder accepts Boolean, integer and text values in `defines`. The test checks that a list value produces no realisation.

The test first requests `agenda` without a cached `calendar`. The service must return `Input_Absent` and leave no realisation. The test then builds `calendar`. Its `module` output supplies the import for `agenda`.

For each recipe, `Cache_Only` reports a miss. With `Prefer_Cache`, an isolated Formula process generates the build program and its closed source table. It writes `module` and `debug` to an empty store.

The test compares every module byte with the host file. It checks the debug object's procedure table and module hash. A second `Cache_Only` request must return the same output tree. Changing the mode must give a miss.

## Publish and verify the four catalog builds

Run `nix develop -c modustool cache-modules publish --debug --jobs=2 --endpoint=IP:PORT --signer-key PATH`. For release builds, replace `--debug` with `--release`.

The command starts a fresh recipes machine. Each closure stream on its scratch disk contains the canonical recipe, module, debug object and output tree. The host checks all four streams before uploading any object. It signs each realisation after uploading its objects. The signing key stays on the host.

Run `nix develop -c modustool cache-modules verify --endpoint=IP:PORT`. The reader uses the pinned public key. It checks each signature and compares every frame with the last recipes disk. A new machine run replaces that disk.

## Historical build with Odin

The following measurements and commands refer to the former Odin build. They explain the earlier sources of variation.

- The flake pins one commit of a fork of Odin: the release `dev-2026-11a` and the option `-debug-info:<none|full|same-code>` (`flake.nix`, `odinRelease`). The fork applies no patch file. With no such option on the command line, the fork gives the output of the release (section 8).
- The build of a module asks for the kind of debug information `same-code`, which adds no instruction, and `llc` schedules the machine instructions top-down (section 8).
- The compiler runs on all its threads: no build passes `-thread-count` (section 7).
- The compiler and `llc` use LLVM 18 with one commit of LLVM 21: dead store elimination works in a fixed order, so the debug records of a buffer come in one order (section 9).
- Each full check builds everything two times and compares every output, then builds every module a third time with no debug information and compares each module (sections 6 and 8).
- A usual build keeps a module whose inputs are the same as at its last build ("The incremental build and the same bytes"). Each build of a check is a whole build.
- Sections 1 to 5 are the record of a fault of the older release `dev-2026-05`, its correction by a patch, and the measures. That patch is no longer applied, and its file is no longer in the repository.

**The commands.**

| Command | What it does | When to use it |
|---|---|---|
| `modustool check` | Builds the modules and the boot program a second time and compares each output with the first build, byte for byte. The two builds are whole builds | At each full check (`modustool screenshots` runs the same second build): it catches a compiler that lost the rule |
| `modustool repeat <module> <count>` | Builds one module `count` times, with no machine, and counts the distinct results of each output | After a change of one module that looks nondeterministic |
| `modustool repeat all <count> [host_processes]` | The same for every module and the boot program, one row each | After a change of the compiler, of its flags or of LLVM |

**What a build is not.** The rule covers the modules, their intermediate outputs, the resources and the boot program. It does not cover the tool `modustool` itself, which is not a module (section 6).

**For whom.** A reader who changes the compiler, its flags or the tool that builds the modules.

**The map of this document.** "The outputs that the tool compares" and "What the build does to give the same bytes": the mechanism of today. "The incremental build and the same bytes": why a build can keep an output. "1. The cause" to "5. The parallelism of the tool": the fault of the old release and its patch. "6. What is proved, and what is not". "6a. The release dev-2026-11a of the compiler" and "7. The compiler on all its threads": the release that the compiler of today starts from. "8. The debug information": the option that the fork adds, and why debug information does not change the identity of a module. "9. The order of dead store elimination": a fault of LLVM 18 that changed the order of debug records, and the commit that corrects it.

## The outputs that the tool compares

The tool compares each output of a build, not only the module. A difference in the LLVM IR or in the object is the early sign: an object can differ while the module made from it is still the same bytes, and the next change of the source then makes the module differ.

| Output | File | Who makes it |
|---|---|---|
| The module | `build/modules/<name>.module` | the converter of the tool, from the linked file |
| Its LLVM IR | `build/modules/<name>/<name>.ll` | the Odin compiler |
| Its object | `build/modules/<name>/objects/<name>.o` | `llc`, from the LLVM IR |
| Its debug object | `build/modules/<name>.debug` | the tool, from the DWARF of the linked file |
| Each pointer theme file | `build/pointers/*.pointers` | the tool (`docs/POINTERS.md`); compared by `check` only |
| The boot program and its object | `build/boot/main/BOOTX64.EFI`, `build/boot/main/boot.obj` (the boot program of the main boot volume) | `lld-link`, the Odin compiler |

When an output differs:

- Each distinct content stays in `build/different_builds/<owner>/` (the name of the module, `pointers` or `boot`), as `<file name>.variant_1`, `.variant_2`, and so on. No build resets this folder; each `check` and each `repeat` empties it first.
- The tool prints where the first difference is: the line of an LLVM IR file with the two lines, the part of a module file, the byte of another file.
- `check` fails with the line `modustool: test failed: the <kind> <path> is not the same bytes after a second build`.

When no output differs, `check` prints one line with the counts, for example "84 modules, their LLVM IR, their objects and their debug objects, 2 pointer theme files, and the boot program and its object are the same bytes after a second build". It writes the same line in `build/reproducible_build.txt`, which the site quotes.

`repeat` prints one summary for each output, in the form `1 distinct in 30 builds`, or `3 distinct in 30 builds: 27, 2, 1` with the count of builds of each distinct result. `repeat all` prints a table: the module, the builds, then the distinct files, LLVM IR files, objects and debug objects. Its count is 2 or more. Its exit status is a failure when one output has more than one distinct content.

## What the build does to give the same bytes

A deterministic compiler is necessary and not sufficient: the build itself must put no fact of the host in an output. `build_module` (`tools/modustool/commands/build.fm`) does this:

- **No path of the build folder.** The compiler gets `-source-code-locations:filename`: a message of a check holds the file name and the line, not the full path. So the hash of a module does not depend on the folder of the build.
- **No build identifier.** The linker gets `--build-id=none`.
- **An empty folder for each build.** The tool resets the folder of the objects and the folder of the LLVM IR before it compiles, so no file of an earlier build enters the link.
- **A fixed order.** The boot image holds the modules in the order of the build, which the tool computes from the module descriptions (each module after its imports and its children, then the order of the names), not in the order in which the host processes end.
- **A pinned compiler.** The flake pins the compiler by one commit of a fork of Odin and the hash of its sources: the release `dev-2026-11a`, then 9 commits that add the option `-debug-info`. The flake applies no patch file: the changes are commits of the fork. The compiler links LLVM 18 with one commit of LLVM 21, which the flake fetches by its hash (section 9). `llc` comes from that LLVM. `flake.lock` pins the other tools.
- **A kind of debug information that adds no instruction.** The compile of a module passes `-debug-info:same-code`, not `-debug` (`module_compile_command`). Reason: `-debug` makes the compiler add instructions that only help a debugger, and it sets the constant `ODIN_DEBUG`, which a source can read. Both make another module. With `same-code` the compiler gives LLVM the code of a build with no debug information (section 8).
- **One direction of the instruction scheduler.** `llc` gets `-misched-topdown` (`module_object_command`). Reason: in its bottom-up direction, the scheduler of machine instructions of LLVM 18 orders some register copies in another way when debug instructions stand in the block. The two builds of the kernel then differ with and without debug information. In the top-down direction they are the same bytes (section 8).
- **No path of the host in a debug object.** A source path in a debug object is from the root of the repository or of the Odin installation. The tool refuses to write a debug object that holds an absolute path or the folder of the build (section 8).
- **No unwind table.** After `llc` the tool removes the section `.eh_frame` from the object of a module (`llvm-objcopy`). No part of the system reads it: the converter leaves it out of the module, and a stack trace walks the frame pointers. With debug information `llc` writes an entry for more functions, so the section has another size and the code after it has other addresses: a module was not the same bytes with and without debug information.
- **No time of the compile.** With debug information the compiler writes the time of the compile in the debug information of each package, as the value of the constant `ODIN_COMPILE_TIMESTAMP`. No source of the system reads it. The tool writes 0 for that value in the LLVM IR before `llc` makes the object (`llvm_ir_without_compile_time`, `tools/modustool/commands/build.fm`), so the LLVM IR, the object and the debug object of two builds are the same bytes.

## The incremental build and the same bytes

The rule of this document is that the same inputs give the same bytes. The incremental build uses the rule in the other direction: when the inputs of a module are the same as at its last build, its output of that build is the output that a new build would give, so the tool keeps it and starts no compiler. `TOOLS.md`, "The incremental build", says what an input is and when a module is kept.

Three facts keep the two rules apart:

- **The proof never rests on a kept output.** A check that compares two builds must run the compiler two times. `check` and `repeat` build whole (`screenshots` takes the second build of `check` from the check of the flake), and the procedures of the second build (`outputs_same_after_second_build`, `modules_same_without_debug_information`) set the whole build themselves. A build that kept its outputs would compare a file with itself.
- **A kept output is as sound as the list of the inputs.** The rule of the same bytes says nothing about an input that the build key does not hold. So the key of the compile step of a module holds each file that the compiler lists, every file of the folder of each package, the commands with each flag, the host programs of the build and the sources of the tool; the key of its conversion holds that key, the linked file and the module file of each import; and the tool builds in every case of doubt. The compile step reads no file of an import, so its key holds none (`TOOLS.md`, "The incremental build", has the reason for each way in which an import reaches an importer).
- **A compiler that loses the rule is still caught.** With a compiler that is not deterministic, a kept module is one of the distinct results of its inputs: a valid module, with a valid hash, and each module that imports it names that hash. The next full check builds whole two times and finds the difference.

A boot volume is kept by the same rule, each with its own build key and its own build record. A command that boots some volumes only builds those; a volume that it does not build can be the volume of older sources, so the tool starts a machine only from a volume that the build of the same host process built or kept. The second build of a check builds the main boot volume again in its own host process, with no record read.

The LLVM IR and the object of a kept module stay from the build that made the module. No step of a usual build reads them; the checks that read them build whole first.

## 1. The cause

The analysis below is of the tag `dev-2026-05` of Odin; the line numbers are of that source. The release `dev-2026-11a` is in sections 6 and 7.

- `src/main.cpp`, `init_global_thread_pool`: `worker_count = thread_count; // +1`. So `-thread-count:1` gives the main thread and one worker. A count of `/proc/PID/task` during a build gave 2 threads.
- `src/checker.cpp`, `check_collect_entities_all`: one pool task for each file. Each task calls `add_entity_and_decl_info`, which adds the entities of its file to the shared queue `info.entity_queue` (`mpsc_enqueue`). The worker steals tasks of the main thread, so the order of that queue changes from one build to the next.
- `check_add_entities_from_queues` turns that queue into `info.entities`. `check_all_global_entities` and `check_unchecked_bodies` walk the declarations in that order. That order sets the order of the instances of polymorphic procedures and of the types in the LLVM module. The inliner of `-o:speed` works in that order, so the machine code changes too.
- `global_entity_id` (`src/entity.cpp`) gives each entity its number in the order of creation. The name of a static variable of a procedure carries that number (`lb_build_static_variables`, `src/llvm_backend_stmt.cpp`): so that name changes from one build to another.
- `-no-threaded-checker` changes only `check_procedure_bodies`. The other phases use the pool.

Measured with the stock compiler and the flags of the tool, the host process pinned to one processor: `console` gave 3 distinct LLVM IR files in 60 builds (49, 10, 1), and `host` gave 2 (56, 4).

## 2. The correction

For `dev-2026-05`, the patch `thread_count_counts_the_main_thread.patch` corrected the compiler. The flake applied it until the release `dev-2026-11a` made it needless (section 7). With the patch, `-thread-count:N` means N threads in all, as the backend of the compiler already counts. With `-thread-count:1` no worker exists, and the main thread runs each task in one order. A thread that waits for the fields of an `#soa` type with no worker runs the tasks of its own queue.

Two other forms do not correct it:
- A flag or an environment variable of the stock compiler: none gives one thread.
- `-o:none` IR, a sort by the tool, then `opt -O3`: this changes the code of each module and leaves the cause in the compiler.

## 3. The compile time

One module, the stock compiler (`-thread-count:1 -no-threaded-checker`, 2 threads) against the patched compiler (`-thread-count:1`, 1 thread). Each value is the least of 5 runs. The runs of the two compilers alternate. The host load was 13 (`uptime`, 16:03).

| Module | Stock | Patched |
|---|---|---|
| `console` | 2.27 s | 2.35 s |
| `kernel` | 1.23 s | 1.23 s |

The Odin step of all 61 modules, the two compilers one after the other on each module, at a load of 17 to 28: 39.2 s against 40.3 s, then 32.9 s against 34.1 s. The processor time was equal (36.5 s against 36.3 s, then 32.4 s against 32.4 s). The second thread of the stock compiler saves about 3 % of the wall time. The parallel build of the tool (section 5) gives more.

## 4. A deterministic order inside the compiler

A compiler that uses several threads gives one result only with a fixed order at each place where the threads meet. The places in `dev-2026-05`:

- **Parser** (`src/parser.cpp`): `parser_add_package` gives `pkg->id` in the order in which the parse tasks end. The files of a package are sorted by name later (`sort_file_by_name`, `src/checker.cpp`), but the packages are not: the order of the file names of the source locations changed in `kernel.module` between two builds.
- **Checker queues** (`src/checker.cpp`, `src/check_decl.cpp`, `src/check_type.cpp`):
  - `info.entity_queue` (`add_entity_and_decl_info`) and `info.definition_queue`.
  - `pkg->exported_entity_queue`, a queue with several readers (`check_export_entities`).
  - `info.all_procedures_queue` (`check_procedure_later`) and `procs_to_check`.
  - `soa_types_to_complete`, `global_untyped_queue`, `required_global_variable_queue` and the other queues of `check_decl.cpp`.
- **Counters that become names**:
  - `global_entity_id` (`src/entity.cpp`): the names of static variables.
  - `m->global_array_index.fetch_add` (`src/llvm_backend_general.cpp`, `src/llvm_backend_const.cpp`, `src/llvm_backend_proc.cpp`): the names of constant globals.
  - `name_id.fetch_add` (`src/llvm_backend_general.cpp`): the names `$anon-N`.
- **Backend** (`src/llvm_backend.cpp`): `m->procedures_to_generate` and `m->generated_procedures`. `llvm_global_entity_cmp` sorts the first global procedures and types by their place in the source. The instances that the backend makes later keep the order of the queue.

A sort of the output after the fact is not enough. The order and the names exist before the LLVM optimization. The inliner works in the order of the call graph that it receives, and one inline decision changes the cost of the next one. A sort of the optimized IR cannot give back the code that another order gave. So each merge of a queue must sort by a stable key (the file path, then the offset in the file), and each counter must give its numbers after that sort.

This patch is not written. The estimate: several hundred lines in about 8 files, against the 91 lines of the patch file for `dev-2026-05` (31 lines of code changed, the rest is its reason). For the upstream project, offer the small fix first: `-thread-count:1` that gives two threads is a fault with a small, clear fix. Offer the wide patch only after `modustool repeat all` proves it with several threads.

## 5. The parallelism of the tool

The parallelism is one level up: `modustool build` runs one host process of the compiler for each module, several at once, and assembles the boot image in the fixed order of the build (`tools/modustool/commands/build.fm`, `tools/modustool`).

- **One host process for each step of a module.** The compile step of a module runs in its own host process of the tool (the command `module`), which runs one compiler; its conversion runs in another host process, after the compile steps of its level. The tool runs as many host processes at once as the host has processors; `modustool build <host_processes>` and `repeat all <count> <host_processes>` set another count.
- **Levels.** A module needs the files of its imports at its conversion: their hashes go into its import table. So a module with no import is in level 0, and a module is in the level after the highest level of its imports. Each level starts after the level before it ended.
- **No shared file.** Each module writes only in its own folder and its own `<name>.module`, so two host processes never write one file.
- **One order of the output.** The tool keeps the output of each host process and prints it whole, in the order of the build.

Measured with one compiler thread for each host process, the whole `modustool build` in alternation, host load 20 to 46: one module host process at a time (`build 1`) 171 s and 99 s; 16 at once 82 s and 58 s. The load was above 8, so these numbers are not a valid measure of speed: they show the order of the gain only.

## 6. What is proved, and what is not

Proved:
- `modustool repeat all 100` with the patched compiler, under a host load of 9.5 to 62: one module, one LLVM IR file and one object for each of 61 modules, and one boot program and one object.
- Each full check builds everything two times and compares the module, the LLVM IR, the object and the debug object of each module, the pointer theme files, and the boot program and its object (`outputs_same_after_second_build` in `tools/modustool/commands/build.fm`). The module descriptions had 89 modules on the day of these measures; the counts 61, 64 and 88 in this document are those of the day of each measure.
- Each full check then builds every module a third time with no debug information and compares each module with the module of the build (`modules_same_without_debug_information`). With the compiler and the flags of today: "89 modules are the same bytes with and without debug information" (section 8).
- With no option `-debug-info`, the fork gives the output of the release: the LLVM IR of 88 modules is the same bytes without `-debug`, and the same except the time of the compile with `-debug` (section 8).

Not proved:
- That debug information never changes the machine code. For the code that the compiler gives to LLVM it is the rule of the option. For the machine code that LLVM makes from it, it is a measure on the modules of this system: the third build of each full check is the proof (section 8).
- Another version of the Odin compiler or of LLVM. A new version needs `repeat all` again.
- Another host, or another count of processors.
- The wait for an `#soa` type with no worker. No small module of the tests reached that case, and two of them crash the stock compiler too.
- The tool `modustool` itself. With the default count of threads, 6 builds gave 6 distinct files. It is not a module: no process of the system names it by its hash, so the rule does not cover it.

## 6a. The release dev-2026-11a of the compiler

`flake.nix` pins the release `dev-2026-11a` itself, and not the release of Nixpkgs; on 2026-11-11 Nixpkgs was six releases behind. At the time of this section the flake fetched the release by its tag and its hash. It now fetches one commit of a fork that starts from that release (section 8).

What changed in the compiler for this subject, read in its release notes and in its source:

- The fault of section 1 is still there: `init_global_thread_pool` makes `thread_count` workers beside the main thread. The patch for this release is one line (`worker_count = thread_count - 1`).
- `wait_signal_until_available` has no caller left in the compiler, so the second part of the patch for `dev-2026-05` (a thread that waits runs the tasks of its own queue) is not needed.
- The release notes of `dev-2026-10` say: the whole semantic checker runs on several threads, the check of the globals gives an order of the code that does not depend on the threads, and the polymorphic procedures were rewritten with corrections of races. The queues of the checker are one queue for each thread. So the question of section 4 (a deterministic order with several threads) has a better start: it must be measured with `modustool repeat all` and more than one thread before any wide patch is written.

## 7. The compiler on all its threads

Two measures, on 2026-11-11, with the release `dev-2026-11a`. At that time the flake built the release as it is, with no patch and no fork:

- 30 builds each of `console`, `host`, `root` and `compositor` with `-thread-count` 1, 4 and 16, the patch of one line applied: one LLVM IR for each module, and the same one for the three counts (90 builds, 1 hash, four times).
- `modustool repeat all 20` with the compiler as its release gives it (no patch), with no `-thread-count` (the compiler takes one thread for each processor, 16 here), one module host process for each processor, a host load of 24 to 42: 64 modules with 1 distinct module, 1 distinct LLVM IR and 1 distinct object each, and the boot program with 1 distinct file and 1 distinct object.

So the flake applied no patch for the threads, and no build passes `-thread-count`: both are still true. Since these measures the flake pins a fork of that release, which adds one option for the debug information and is the release without it (section 8). Sections 1 to 5 describe the fault of the release `dev-2026-05`. The check of each full check stays: it builds two times and compares each output, so a compiler that loses this property is caught at the next check.

**After a change of the release of the compiler**, run `modustool repeat all <count>` before the change is merged: two builds of a full check find a fault that shows in half of the builds, and can miss one that shows in one build of sixty (section 1 has such a case: 49, 10 and 1).

Limits: one host, one release, 20 builds of each module. `modustool repeat all 100` on a quiet host is not done.

## 8. The debug information

The tool compiles each module with debug information, for the tables of its debug object (`MODULE_CONTRACT.md`, "Debug information"). A debug object says which line of the source an address of the module belongs to; it is a separate file, named by the hash of its module. The identity of a module must not depend on it: a module built with debug information and the same module built without it must be the same bytes.

**Why.** A module can be built with no debug information, also by a third party. Its debug object can then be made later from the same sources: the build with debug information gives the same module, with the same hash, and the debug object names that hash. The design, with the forms that were refused, is in `src/md/infrastructure/debug_information_and_code.md`.

### The option of the compiler

The option `-debug` of the Odin compiler does three things: it writes debug information, it defines the constant `ODIN_DEBUG`, and it makes `-o:none` the default. With it the compiler also adds instructions that only help a debugger. So a build with `-debug` is not the module of a build without it. The fork of the compiler that the flake pins makes the first of the three things an option of its own:

| Value | What the compiler writes |
|---|---|
| `-debug-info:none` | No debug information |
| `-debug-info:full` | Debug information, with aids for a debugger that add instructions to the code |
| `-debug-info:same-code` | Debug information that adds no instruction |

- **The rule of `same-code`.** For any other flags F, the code that the compiler gives to LLVM for `F -debug-info:same-code` is the code for `F -debug-info:none`. The rule has no exception for an optimization mode.
- **The constant.** The option does not define `ODIN_DEBUG` and does not change the default of `-o`. With `-debug-info:same-code` and no `-debug`, `ODIN_DEBUG` is false. No constant of the language says which kind of debug information is written: a source that can read it can change with it.
- **The default.** The default is `full` with `-debug` and `none` without it. A command line that does not name the option builds what the release builds. Measured on 88 modules of this system: the LLVM IR is the same bytes as the IR of the release without `-debug`, and the same except the time of the compile with `-debug`. The tests of the Odin project give the same results with the fork and with the release.
- **Where the compiler obeys the rule.** Eight places of the compiler make code only when debug information is written. Five help a debugger: a stack slot that holds the address of a variable, a block for a label, a copy of the range value of a `#soa` loop, the attribute that forbids the inlining of the procedures of a map type, and separate modules for the debug types. Three come from the way in which LLVM treats a debug declaration or a debug value. With `same-code` none of the eight makes code.

### How the build asks for it

- **The compile.** `module_compile_command` (`tools/modustool/commands/build.fm`) passes `-debug-info:same-code`, and no `-debug`. The build with no debug information passes neither.
- **The object.** `module_object_command` passes `-misched-topdown` to `llc`, in both builds. Reason: the rule of the option ends at the code that LLVM receives. In its bottom-up direction, the scheduler of machine instructions of LLVM 18 orders some register copies in another way when debug instructions stand in the block.
- **The module.** The converter copies the segments of the linked file only: the sections `.debug_*` are not in the module.
- **The unwind table and the time of the compile** are removed for the same purpose ("What the build does to give the same bytes").

### The proof

- The proof is a build: after the second build, `modustool check` builds every module a third time with no debug information, in `build/modules_without_debug_information`, and compares each module byte for byte with the module of the build. A difference fails the check and names the part of the module where it is: `modustool: test failed: the module <name> is not the same bytes without debug information`.
- When no module differs, the check prints "N modules are the same bytes with and without debug information: the debug objects change no module". With the compiler and the flags of today, N is 89.
- The third build is a condition of the full check, not a measure that the check prints. A rule that no check enforces holds by habit only.

### What was measured

The same 88 modules, with the flags of the build except the optimization mode, `llc -O3` of LLVM 18.1.8. The count is the modules whose code and data are the same bytes with `-debug-info:same-code` and with no debug information.

| Optimization mode | The same bytes | The modules that differ |
|---|---|---|
| `-o:none` | 88 of 88 | none |
| `-o:minimal` | 88 of 88 | none |
| `-o:size` | 85 of 88 | `kernel`, `kernel_without_return_check`, `manual` |
| `-o:speed`, the mode of the build | 86 of 88 | `kernel`, `kernel_without_return_check` |
| `-o:speed` with `llc -misched-topdown`, the build of today | 88 of 88 | none |

- With `-debug`, before the option, 3 of the 88 modules differed: the two builds of the kernel and `inspect`.
- The modules that differ at `-o:speed` and `-o:size` get the same LLVM IR from the compiler, and the same IR after the optimization passes. The difference is made inside the code generator of LLVM.
- So this sentence is false as a general claim: "LLVM does not let a debug location change the code that it emits". LLVM states it as a goal. LLVM 18 breaks it in its scheduler of machine instructions, in its inliner and in its fast instruction selector, and LLVM 19 and 22 still break it in a few procedures of the tests of the Odin project.

### What a debugger loses

The kind `same-code` gives a debugger less than `full`. For this system, which builds with `-o:speed` (`llvm-dwarfdump --statistics`, `same-code` against `-debug`):

- `kernel`: the same count of variables, the same count with a location, and the same bytes covered by a location.
- `inspect`: the same count of variables and the same count with a location. The locations of the local variables cover 0.3 % fewer bytes (631808 against 633745).
- The line tables have the same count of rows.

In general, for a program that uses the compiler with this kind:

- A variable that is not in a stack slot of its own can read as "optimized out" where its value is not live: a pointer parameter, a parameter passed by pointer, the context, a named result.
- A label has no block of its own.
- The range value of a loop over a `#soa` value has no variable.
- The procedures that the compiler generates for a map type can be inlined.
- With `-o:minimal`, no local variable and no parameter is described: the line table, the procedures, the types and the globals only.

### The limits

- **A measure, not a guarantee of LLVM.** The rule is exact for the code that the compiler gives to LLVM. For the machine code it is a measure on these modules, with this version of LLVM. A change of a source, of a flag or of LLVM can show a new difference. The third build of each full check is the proof.
- **`-misched-topdown` changes the code.** Against a build with the default direction, the code of 79 of the 88 modules differs. The effect on the speed of the code is not measured.
- **The fork.** The option is not in the Odin project: no pull request is sent. The flake pins the commit of the fork.
- **Not run.** The debugger of this system was not run against the two kinds. The comparison of what a debugger loses is on counts of the debug information.

### The debug object

- The debug object is an output of the build like the others: the second build compares it too, and `modustool repeat` counts its distinct contents in a column of its own. A source path in it is from the root of the repository or of the Odin installation, never absolute: the tool refuses to write a debug object with an absolute path of a file or with the folder of the build in its bytes, so it does not depend on the folder or the host of the build.

## 9. The order of dead store elimination

A buffer declared inside a loop of `console` gave another LLVM IR and another object at each build. The module and the debug object were the same bytes. The cause is in LLVM 18, and the flake corrects it at its source. The design, with the refused forms, is in `src/md/infrastructure/llvm_of_the_build.md`.

### The symptom

- `palette_candidates_give` (`src/modules/system/console/palette_provider.fm`) declares `value_buffer: [16]u8` inside a loop over the strategies. The optimizer unrolls the loop, and each copy of the loop zeroes the buffer with one `memset`.
- `modustool repeat console 12`: 5 distinct LLVM IR files in 12 builds (2, 1, 5, 2, 2), 3 distinct objects, 1 distinct module, 1 distinct debug object.
- Each difference is the order of three lines `llvm.dbg.assign` of `value_buffer`, with the fragments 0 to 40, 0 to 32 and 0 to 88 bits, the value 0 and the address `ptr undef`. No other line differs.

### What is not the cause

| Test | Distinct LLVM IR | What it shows |
|---|---|---|
| The compiler as the build runs it, 10 builds | 6 | The fault |
| The same, with no address randomization (`setarch -R`) | 6 | The cause is not the place of the host process in memory |
| The same, with `-thread-count:1` | 5 | The flag does not remove it; with this release it still leaves two threads (section 6a) |
| `-o:none -use-single-module`, so no optimization pass runs, 8 builds | 1 | The IR that the compiler gives to the optimizer is the same at each build |
| `opt -passes="function(declare-to-assign),default<O3>"` on that IR, 8 runs | 1 | The passes alone give one result from one input in one thread |

### The cause

- **Assignment tracking.** When the compiler writes debug information with an optimization mode above `none`, it runs the pass `declare-to-assign` first. The release does it, for `-debug` and for `-debug-info:same-code`. Each store to a variable then has a debug record `llvm.dbg.assign` linked to it by an identifier. The copies of an unrolled loop share the identifier of the store that they copy.
- **Dead store elimination.** When a later store overwrites a part of an earlier one, the pass makes the earlier store shorter: here, the `memset` of a copy of the loop that the next copy overwrites in part. `removePartiallyOverlappedStores` (`llvm/lib/Transforms/Scalar/DeadStoreElimination.cpp`) visits the stores to shorten in the order of a `DenseMap` keyed by the address of each instruction in memory.
- **The records.** For each shortened store, `shortenAssignment` adds a record for the dead part after each record linked to that store. The three `memset` share one identifier, so the three new records stand together after each shared record, in the order of the visit.
- **The addresses.** The compiler allocates on several threads, so the address of an instruction changes from one build to the next, also with no address randomization. So does the order of a table keyed by addresses. `opt` in one thread on one input did not show it. This is an inference from the tests above: no test traced the allocations.
- The shortening of each store does not depend on the others, so the instructions are the same in each order: the module was the same bytes. The object differed in its debug sections.

### The correction

- LLVM commit `c833746c6c06` ("[DSE] Make iter order deterministic in removePartiallyOverlappedStores") changes the `DenseMap` into a `MapVector`, which keeps the order of insertion: the order of the instructions in the function. It is in LLVM 21. LLVM 19 and 20 do not have it.
- The flake builds LLVM 18.1.8 of Nixpkgs with that commit, fetched by its hash (`flake.nix`, `llvm`). The Odin compiler links that LLVM, and `llc` comes from it.
- No binary cache has this LLVM. A machine with no copy in its store builds it once: 29 minutes on a host with 16 processors under load. The tests of LLVM do not run.

### The measures

The source with the buffer inside the loop, `modustool repeat <module> <count>`, the stock LLVM 18 against LLVM 18 with the commit:

| Module | Stock: distinct LLVM IR | Stock: distinct objects | With the commit: distinct LLVM IR | With the commit: distinct objects |
|---|---|---|---|---|
| `console` | 5 in 8 | 3 in 8 | 1 in 20 | 1 in 20 |
| `compositor` | 1 in 8 | 1 in 8 | 1 in 8 | 1 in 8 |
| `terminal` | 1 in 8 | 1 in 8 | 1 in 8 | 1 in 8 |
| `storage` | 1 in 8 | 1 in 8 | 1 in 8 | 1 in 8 |

- `modustool repeat all 8` with the commit, the buffer inside the loop: 94 modules with 1 distinct module, 1 distinct LLVM IR, 1 distinct object and 1 distinct debug object each, and the boot program with 1 distinct file and 1 distinct object.
- The module and the debug object of `console` are the same bytes with the stock LLVM and with the commit. The commit changes the order of debug records, and no instruction.
- So the buffer of `palette_candidates_give` is declared again where the code reads best, inside the loop.

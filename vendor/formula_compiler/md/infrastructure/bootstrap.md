# The bootstrap of the compiler

## Purpose

The Modus entry point starts with an empty context. The build supplies both allocators from its own arena.
No allocation in the compiler depends on a host context or outlives the synchronous call.

On modus a reservation consumes the process budget even before the first write. The caller can limit each scratch arena of a worker or interpreter. A nested workspace with borrowed inputs reserves the same space as the outer program. Hosts with sparse reservations keep the default address range for large procedures.

Use the full reservation for a nested workspace. On Windows the buffer length counts only the pages committed so far.

Build programs write to the output procedure of the caller. The procedure sees the file name and borrows the bytes only for the call. It can refuse an unexpected name or size. The caller publishes the results only after the entire build succeeds.

The native compiler receives a closed table of borrowed files. The caller keeps the paths and bytes alive through code generation. Paths use the same normalized spelling as imports. Strict byte order rejects duplicate names and gives each folder the order of a host build. An absent path stays absent. Project discovery, disk caches and editor overrides cannot supply a missing input. Nested workspaces inherit the table. The caller binds collections explicitly and receives the same module bytes that the command line writes.

Formula bootstraps from plain-text hexadecimal seeds to a self-hosted native compiler with zero C compiler, zero assembler, zero linker, and zero external libraries. This document records why the bootstrap moved from C11 to the zero-C Trusting-Trust seed chain and how Formula integrates with `modus`.

## History: C11 seed (Phase 1) to zero-C seed (Phase 2)

1. **Initial C11 stage**: On 2026-12-01, the compiler started in freestanding C11 (`bootstrap/*.c`), compiled identically by `clang` and `chibicc`. That kept the early compiler small while the language stabilized.
2. **Phase 1 freeze**: Once the pure-Formula compiler in `src/` reached 100% test parity and cryptographic debug and release fixed points, `bootstrap/*.c` was reduced to a debug-only Stage 0 seed whose sole job was compiling `src/` into `stage1`.
3. **Phase 2 cutover (current)**: `bootstrap/` replaced the C11 compiler completely with a zero-C Trusting-Trust seed chain (`hex0 -> hex2 -> m0 -> proto -> bridge -> seed -> bootstrap`) on both Linux x86-64 (ELF64) and Windows x86-64 (PE32+). All `bootstrap/*.c`, `bootstrap/*.h`, `bootstrap/system_linux.s`, `bootstrap/formula.rc`, `bootstrap/formula.ico`, and `src/build.fm` files were deleted.

## Current zero-C bootstrap chain

Check procedure bodies of at least 32 tokens across the library, compiler and project tools.
Compare source tokens, not lines or procedure names. Keep literals and references
to other procedures significant. Name both locations so the author can choose the
shared implementation. Include the signature for a single return expression. For
example, single and double precision dot products use the same expression.

The compiler, tests and tool use the same host queries. Check direct procfs paths for
data already supplied by startup, CPUID or uname. Keep procfs for Linux interfaces
that need it, such as the running executable and the task list.

The release workflow verifies two builds with the same commit input. It passes that commit to
`formulatool package` so the tool stages the verified binary. The local build cache has no record
of these builds. Asking it for a fresh compiler would replace the binary with an unmarked build.
The extracted archive must report the requested commit before publication.

```text
hex0.hex -> hex0 -> hex2 -> m0 -> proto -> bridge -> seed -> bootstrap -> debug-1 == debug-2 (build/formula-debug) -> release-1 == release-2 (build/formula)
```

- **Linux**: `sh bootstrap/linux/bootstrap.sh` writes `build/bootstrap/seed/*` and `build/bootstrap/stages/bootstrap`, requiring only POSIX `sh`, `awk`, `printf`, `cat`, `chmod`, `cmp`, and `mkdir`. `formulaPackage` in `flake.nix` builds inside `pkgs.stdenvNoCC` with `nativeBuildInputs = []`.
  The Nix compiler carries the interpreter and library paths for dynamic Linux programs.
  Keep the loader paired with glibc. Include Vulkan and XCB for native rendering.
  The install check runs a program with an empty tool search path and no display.
  This catches accidental dependencies on a developer shell, system linker or GPU.
- **Windows**: `bootstrap\windows\bootstrap.ps1` (or `bootstrap\windows\bootstrap.cmd`) requires zero installed build tools (only stock PowerShell + `certutil`).
- **Fixed points**: `bootstrap --threads 1 build src/driver -o debug-1`, then `debug-1 build src/driver -o debug-2` verifies `debug-1 == debug-2` -> `build/formula-debug`. Then `debug-1 build src/driver --release` -> `release-1` and `release-1 build src/driver --release` -> `release-2` verify `release-1 == release-2` -> `build/formula`. Pass `--test` / `-Test` to run the seed tests (capturing negative-test output so passing builds stay clean).
- **Diverse double compilation proof**: `debug-1` built from the zero-C `hex0 -> ... -> seed -> bootstrap` chain reproduces the exact same SHA-256 hash (`d73eea97289ff4c2a152099eadb0ed5b8250aef4c17de62064118821542edfc7`) that the deleted C11 `clang`/`chibicc` seed previously produced, proving equivalence across independent bootstrap lineages.

Read [bootstrap_seed.md](bootstrap_seed.md) for stage-by-stage technical details and W^X binary invariants.

## The pin of modus

The pinned revision predates error enums. Apply the status declarations in
`nix/modus-error-enums.patch` to the integration source. Each enum already names zero
as success. The second patch records explicit discards from `migrate --rule E5087`.
Generic bodies need explicit discards for `system.call` and two deferred calls to `memory_unmap`.
Include the font adapter in `modus:trame_host`. Only a run with `TRAME_SOURCE` checks its six collection writes.
Check both patches against the pinned tree. Remove them when the pin contains the edits.

- **One checkout supplies both hashes and the reader.** `lexicon.lex` names `sachahjkl/modus`. `formulatool pin-modus <full-git-revision>` checks the revision that Nix returns before it updates `pins.lex`. It keeps the explicit fields and replaces only the commit, Nix archive hash and tree hash. It hashes the Nix store path with `std:vendor` so Formula needs no vendored copy of Modus.
- **The reader of the pins is a copy of `tools/modustool/pins/pins_reader.nix` of modus**, in `nix/pins_reader.nix`. Nobody edits the copy by hand. A flake check refuses it when it differs byte for byte from the reader in the pinned modus tree.
- **Direct Modus compilation verification (`formulatool modus-tests`)**: compiles the pinned native Modus kernel (`build/modus/modulus`) directly with `build/formula --no-simd` to Modus v9 `.module` (verifying debug and `--release` determinism across 1 and 4 threads) and ELF64 `.o` (verifying 0 forbidden SIMD/x87 instructions via `objdump -d`), compiles the UEFI bootloader (`build/modus/boot`) embedding the compiled kernel `.module` (`--target windows --no-simd --emit obj`, debug and `--release`, deterministic across thread counts), and executes 16 freestanding Modus `@(test)` suites (233 procedures, 919,880 assertions).
- **Refused: a second pin of modus or of its reader.** Two pins of one thing can disagree.

## The modules of modus

- **The step `modus_modules` of `formulatool test` builds each module of `src/modules/` of the pinned modus**, in debug and `--release`. `modus_tests` builds the kernel and the boot. Decided on 2026-12-10: the suite built 16 test packages and no module, so the lowering stopped with an internal error on three of the 186 modules of modus, and no step saw it.
- **The modules are the ones that modustool builds with formula** (`build_modules_formula` in tools/modustool/commands/build.fm of modus):
  - each `module.lex` under `src/modules/` gives one module, or one for each item of its `let ... in [...]` (`script_fonts_planner` gives two);
  - the module has the target `Freestanding`, a form that is not `Kernel`, no source outside, and no `.asm` file;
  - each module that it imports is such a module.
  The toolkit demo also needs a Trame checkout for this language revision.
  Use `TRAME_SOURCE` for that integration. Keep the toolkit out of the compiler's
  dependency graph. Modus pins its own toolkit for the native compiler.
- **Each module builds as modustool compiles it**:
  - its folder of the tree that `MODUS_SOURCE` names;
  - the collections `modus`, `driver`, `internal`, `lex` and `modulus`. Bind `std` to this compiler's library. The source checkout also holds the library of the native Modus compiler, which has its own language revision;
  - `--define TARGET_OS=Freestanding` and each define of its `module.lex`. The Trame demo needs `TARGET_OS=Modus` to select the Modus window driver;
  - an object (`--emit obj`), as a module calls the procedures of the modules that it imports, which modustool binds after the compile.
  - Refused: the copy of `modus_stage`, as a module reads its fonts with `#load` from a path relative to its folder (`../../../../resources/fonts`), which holds only in the tree of the repository. The compiler loads no test file in a build, so the tree gives the files of the view of modustool.
  - Refused: running modustool itself. It passes `--release`, `--collection` and `--out` before `build`, which the compiler refuses since its flags follow their command.
- **All selected modules must build in both modes.** The current pin fixes the last three failures in `panel_display`, `gears` and `code`. Report each failure with its module, folder, mode, exit code and log.
  - On 2026-12-10 the list held `panel_display`, a fault of modus, and the three internal errors of the lowering of formula, in `assemble`, `display_conformance` and `settings` (`store$T` of the writer of modules), `root` (named arguments) and `probe` (a conversion of a slice in a call). The first went the same day: `unaligned_store` of a record (`tests/memory_intrinsics_aggregates.fm`); then `root`: a named argument that takes the address of a local (`tests/named_argument_places.fm`); then `probe`: a constant of a body that a union takes (`tests/union_constant_variants.fm`). The faults of formula in the list are gone.
  - The step found a SIGSEGV of `--release` in `drawing` and `text_rendering`, fixed the same day ([one_ir.md](one_ir.md), "A failed lowering reads no table at NO_VALUE").
- **Time**: 22.5 s on 16 processors, alone, and 94 s of processor. The compiles of a mode run as many at once as the machine has processors, each on one thread. Each worker takes the next module, so a long compile holds one worker only. The first form, which waited for the oldest compile, took 36 s.

## Refused forms

- **Retaining a C11 bootstrap compiler after Phase 2 cutover**: keeping `bootstrap/*.c` duplicates maintenance across two compilers and preserves a C toolchain dependency that the zero-C seed eliminates.
- **Opaque precompiled binary seeds**: every stage from `hex0.hex` onward builds deterministically from human-auditable text files in the repository.

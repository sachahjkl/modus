# The translator from the Odin of modus (retired)

## Retirement

Modus completed its switch to 100% native `.fm` sources in commit `e65c59be88a71bd4d16db7741668796a3b4d858a` (zero `.odin` files in `MODUS_SOURCE/src/` and `tools/`). `tools/translate/main.odin`, the `sachahjkl/Odin` compiler pin in `flake.nix`, and the `translate` subcommand of `tools/formulatool` are retired and removed. `formulatool modus-stage` and `formulatool modus-tests` read native `.fm` sources directly from `MODUS_SOURCE/src/` with zero translation and zero Odin dependency. The sections below record the historical rules and measurements that drove the Formula language design.

## Purpose

The translator converts the Odin of the `src` of modus to formula by rule, so that 606,617 lines are converted and not rewritten. It runs at each check of modus until the switch, because modus keeps changing in Odin until then. Its first output is a report of the constructs that modus uses, which decides the language before its compiler exists.

## The scope

Measured by the report on 2026-12-01:

| Part of modus | Files | Lines | Code lines | Conversion |
|---|---|---|---|---|
| `src` (no `*_test.odin`) | 1,415 | 606,633 | 457,268 | Mechanical: `core:` is imported by 4 files only ("The counts") |
| Tests (`*_test.odin`) | 908 | 277,967 | 227,704 | Not mechanical: 901 of 908 files import `core:testing`. They need a test runner of formula with the same procedures |
| Tools | 324 | 133,950 | 105,958 | Not mechanical: 268 files import `core:` (`fmt` 216, `strings` 195, `os` 130). The tool stays in Odin |

A code line is a line that is not empty and not only a comment.

The switch of modus needs `src` and its tests. The tool is a program of the host, and it can stay in Odin after the switch: the switch does not wait for it.

## Constraints

- **Mechanical.** Each construct of the subset of modus has one rule. A construct with no rule is refused, with its file, line and column. The translator never guesses.
- **Readable output.** The output is the source that modus keeps after the switch: the same names, the same comments at the same places, the same order of declarations.
- **The source of truth stays Odin until the switch.** The translated tree is an output of the check, never edited by hand.

## The chosen form

- **An Odin program** (formerly `tools/translate`, now retired after the switch) built with the Odin compiler of modus. It read each file with `core:odin/parser` of the same release of Odin, and printed formula from the tree. Reason: the parser of the source language is the parser of its compiler; a second parser of Odin in C is code to keep that disappears at the switch.
- **It keeps the comments** by their offsets in the tree.
- **It writes a report**: for each construct, the count of uses and of files, and for each refusal, its place. The report came first: its counts decided the parts of the language ("The counts of `src` and what they decide"). Then it is a measure of each layer ([../../../ROADMAP.md](../../../ROADMAP.md)).

## The rules

Most constructs are the same text, because the syntax of formula is the syntax of Odin:

| Odin | formula |
|---|---|
| Declarations, procedures, records, enumerations, unions, `distinct`, `bit_set`, arrays, slices, `#simd`, `where`, `$T` | The same text |
| `intrinsics.` procedures that modus uses | The same names in `base:intrinsics` of formula |
| `proc "contextless"`, `proc "c"` and `proc "win64"` | The same |
| A procedure type `proc(...)` of the default form | `proc "contextless" (...)`: modus reads no context, and an indirect call through a default type keeps `r15` live ([../features/context.md](../features/context.md), "How the context travels") |
| A default `proc` that reads no context | The same: it pays nothing ([../features/context.md](../features/context.md)) |
| `#load(path)` | `#load(name)` of an input that the build program of modus declares |
| `ODIN_ARCH`, `ODIN_OS`, `ODIN_ENDIAN` | `build_target.ARCH`, `.OS`, `.ENDIAN` of `base:target`, imported as `build_target` (a name that modus does not use): the same members as in Odin. `OS` comes from `--define TARGET_OS=<member>`, `Linux` by default |
| `#config(NAME, default)` | The same; the build program gives the value |
| `when` | `#if` |
| `context = value` | The same: a `push_context` of the rest of the block ([../features/context.md](../features/context.md), "An assignment to the context") |
| `runtime.Context`, `runtime.default_context()` of `base:runtime` | `Context`, `context_default()`: the names of formula. The import of `base:runtime` goes when no other name of it stays (section "base:runtime") |
| `runtime.heap_alloc`, `runtime.heap_free` | The same, in `base:runtime` of formula |
| `#load("name", ...)` | The same; the translator copies the file that it names, when it is inside the folder of the source file, to the same place of the translated tree |
| `package name` | `#module name`: a folder of Odin is a source module of formula ([../features/modules.md](../features/modules.md)) |
| A name that formula reserves and Odin does not: `is` | `is_`, at each use (a declaration, a field, a selector). The report counts each use as `reserved name: is`. `is` is the test `x is P` ([../features/match.md](../features/match.md)); `src` of modus has no such name today |

## base:runtime

8 files of `src` import `base:runtime` of Odin, for four names: `Context` and `default_context` (6 files, the procedures that give a zero context to the cryptography of Odin), `heap_alloc` and `heap_free` (2 files of host tests, tagged `#+build !freestanding`).

- **The names of the context are names of formula.** The translator writes `Context` and `context_default()`. One concept keeps one name: a `runtime.Context` beside `Context` is a second name for the same type.
- **`base:runtime` of formula holds the rest**: `heap_alloc(size, zero_memory := true) -> rawptr` and `heap_free(pointer)`, both `"contextless"`, as in Odin. It is a text of the compiler, as `base:target`, so the import of the translated file stays unchanged. On Linux, a block is a mapping of the system (`mmap`) with its size in the 16 bytes before it, for `munmap`. On another system a call traps, as the runtime of Odin stops on a system with no heap. At compile time the system call stops the run.
- **Refused: `heap_alloc` over `context.allocator`.** The callers are `"contextless"`, so they have no context, and `Allocator` has no call convention until the base library exists.
- **Refused: a module `formula:runtime` in `library`.** The translator then rewrites the path of each import, and a compile finds `library` only from the place of the compiler or `FORMULA_ROOT`: a copy of the compiler elsewhere (the measure of `tmp/`) then fails on each file that imports it.
- **Refused: all four names in `base:runtime`.** That gives `Context` two names in the language.

## The counts of `src` and what they decide

The conversion: `odin run tools/translate -- convert <root of modus> <output folder>` writes each file of `src` that is not a test, `.odin` to `.fm`. The report: `odin run tools/translate -- report <root of modus>` (1,415 files of `src` and 1,232 other files, no file refused by the parser, 33 s on one thread). The counts below are uses in `src` (files in brackets).

| Construct | Uses in `src` | Decision |
|---|---|---|
| Reads of the Odin `context` | 0 | The context of formula does not meet modus ([../features/context.md](../features/context.md)) |
| `context = value` | 19 (8) | In `"contextless"` procedures, before a call of the code of Odin: a `push_context` of the rest of the block |
| Call form `contextless` | 16,991 (1,225) | The same |
| Call form `c` | 962 (244) | The same |
| Call form of Odin (default) | 151 (26) | Translated to `contextless` where it reads no context, which is each case |
| `[dynamic]T` | 1 (1) | Out of the language, as designed: the one use changes in Odin |
| `map` | 0 | Out of the language |
| `any` | 3 (1) | Out of the language: the one file (`boot/trust.odin`) changes in Odin |
| `type_info_of` | 0 | No run-time type information |
| `using` | 15 fields (9) | A field with `using` stays. `using` statements: 0 |
| Polymorphic procedures, `$T` | 123 (55), 300 (67) | As designed |
| Polymorphic records | 20 (14) | As designed |
| `where` | 24 procedures (9), 8 records (4) | As designed |
| `distinct` | 167 (53) | As designed |
| `bit_set` | 132 (76) | As designed |
| Unions | 10 (10); type switches 33 (18) | As designed |
| `#simd` | 26 (12); `simd_` intrinsics 26 kinds | As designed |
| `i128`, `u128` | 51 (3), 78 (16) | As designed |
| Atomics | 15 kinds, `atomic_load` 603 (67) the most | As designed |
| `volatile_load`, `volatile_store` | 230 (61), 139 (45) | As designed |
| `#force_inline` | 535 (137) | As designed |
| `or_return`, `or_else`, `or_break`/`or_continue` | 726 (141), 209 (10), 54 (33) | As designed |
| `---` (no zero) | 109 (22) | As designed |
| Matrices, `bit_field`, `#soa`, `#relative`, `#unroll` | 0 | Not needed by modus. `#soa` stays for the data-oriented code of other users |
| `transmute` | 1,052 (301) | The same |
| Intrinsics | 67 kinds | Each one gets a form in formula; 3 are of WebAssembly (below) |

Attributes that the language must keep:

- **Of the compiler:** `@(private)` 5,106, `@(export)` 591, `@(link_name)` 562, `@(rodata)` 556, `@(require_results)` 132, `@(optimization_mode)` 31, `@(enable_target_feature)` 8, `@(static)` 4, `@(linkage)` 1, `@(require)` 1.
- **Of modus** (the compiler does not know them): `@(log_fact)` 2,859 (178), `@(parameter_ranges)` 7, `@(enum_getters)` 4, `@(member_texts)` 4. The tool of modus reads them from the source today. In formula, a declaration keeps each attribute that the compiler does not know, and the build program reads it in the message `Typechecked`: the build program of modus makes the same tables from them.

## What does not translate mechanically

Each item is changed by hand once, in the Odin source of modus, or gets a rule; the translator stays a printer:

- **Inline assembly**: `asm()` of the fork of Odin, 34 procedures in 5 files (`boot/trust.odin`, `instruction_sets`, `random/entropy` with `rdrand` and `rdseed`, `fault_ring`, `modulus/instructions_amd64.odin`). Formula supports `#asm(...)` procedures natively ([../features/language.md](../features/language.md), "Procedures"), so the translator preserves every `asm(...)` declaration as `#asm(...)` without rewriting it into `base:intrinsics` wrappers (only translating reserved names or target constants in parameter and return types if present).
- **Declarations with no body** (`#foreign _ { name :: proc "c" (...) --- }`): 41 blocks in 34 files. Each one names an export of another module (`days_in_month` of `imports`) or a procedure of an assembly file of the runtime (`system_enter`). formula keeps the declaration with no body; the build program binds it to an import of a module or to the runtime. The translator rewrites `foreign` blocks into `#foreign`: formula reads them as lists of declarations, with the attributes of the block on each. Decision: `name :: #foreign "path"` (5 in modus, each an assembly file of the runtime or the name of a module) is read and dropped, not kept as a record for the build program. The build program of modus knows the assembly files of the runtime and the modules that it builds, so the path adds no fact; a declaration with no body is bound by its name (`@(link_name)` when it has one).
- **The assembly files of the runtime** (`src/runtime/memory.asm`, `enter.asm`): assembled by NASM today. They become assembly of modus that `assemble` reads, or procedures with intrinsics.
- **`core:` in `src`**: 4 files. `aes_impl.odin` of the copy of the cryptography of Odin, two tests of AMD64 vectors whose names do not end in `_test.odin`, and `outside/projects/core_probe`, a probe of `core:` for outside modules. Each one changes in Odin, or stays out of the translation.
- **The call form `win64`**: 25 uses in 2 files of `boot`. formula compiles it: the owner decided on 2026-12-01 that formula builds the boot program too (section "The boot program").
- **WebAssembly**: `modulus` has files for `wasm64p32` (3 intrinsics of WebAssembly, `apic_wasm64p32.odin` and others). formula targets x86-64 only, so the WebAssembly kernel stays with Odin and LLVM.
- **Behaviour that differs.** A program that depends on a detail that formula changes (the order of evaluation of a call's arguments, a result of a float expression contracted by LLVM) is found by the tests, not by the translator.

## The boot program

The workspace reads the staged boot sources directly. The three loaded inputs are relative to that
folder. A tracked link to the stage makes every source archive invalid under MODTREEC v3, even
when the consumer never builds the boot example.

`src/boot` of modus is a UEFI application, not a module. Odin builds it with `-target:freestanding_amd64_win64`, NASM assembles `jump.asm` and `memory.asm`, and `lld-link /subsystem:efi_application /entry:efi_main` links it. formula builds it with no other tool: `examples/modus_boot` compiles `build/modus/boot` and writes `boot.efi` with `std:binary/pe` ([outputs.md](outputs.md), "An EFI application").

- **The borders of the firmware name their call form.** `efi_main`, each procedure of a table of UEFI and `boot_jump` are `proc "win64"` in the source, and formula gives them the Microsoft x64 convention ([../features/language.md](../features/language.md), "Procedures"). The other procedures of `boot` and of the modules that it imports call each other only, so they keep the forms of formula.
- **The target: the system `.Freestanding` of the workspace** (`compiler.workspace_create({system = .Freestanding})` in `examples/modus_boot/build.fm`), as `ODIN_OS` of `freestanding_amd64_win64`; it gives `TARGET_OS=Freestanding` to the code of `boot`. Until 2026-12-11 the command gave `--define TARGET_OS=Freestanding`, which set the system of the build program too ([../features/metaprogramming.md](../features/metaprogramming.md), "The system of a workspace"). No other define: `base:target` has no member for the convention of a target, because no code of modus reads one.
- **Refused: `"c"` as `"win64"` on a UEFI target**, as Odin does for `freestanding_amd64_win64`. No code that formula does not compile calls a procedure `"c"` of `boot`, so the form of `"c"` changes no behaviour there; one meaning of `"c"` for every target is one fact less.
- **`jump.asm` and the two erase routines of `memory.asm` become machine bytes in the build program.** `boot_jump`, `erase_secret_bytes` and `erase_stack_below_the_caller` are declarations with no body (`erase_*` live in the imported module `modus:cryptography/compatibility_crypto`, and `compiler.procedure_place` finds external no-body declarations across imported modules too). The build binds them to the bytes of their instructions (`BOOT_JUMP` in `"win64"` form, `ERASE_SECRET_BYTES` and `ERASE_STACK` in System V `"c"` form, in `examples/modus_boot/build.fm`, one comment for each instruction), as the stub of the ELF wrapper ([outputs.md](outputs.md)). Refused: an intrinsic that loads `rsp` and jumps, which changes the source of modus for one procedure that runs once; the assembler of modus, which reads its own syntax and not the syntax of NASM; reading `jump.asm` and `memory.asm` at build time, which needs an assembler of NASM in formula.
- **`__chkstk`, the copy routines of `memory.asm`, `_fltused` and `_tls_index` have no use.** formula calls no `__chkstk` (the stack of the firmware is all present), and its copies are inline code, not calls of `memcpy` and `memset`. The two variables stay as exports with no reader.
- **The inputs come by `#config`.** `KERNEL_MODULE`, `BOOT_IMAGE` and `SYSTEM_KEY` name the three files that `boot` reads with `#load`, by paths from the folder of its files. The project test and `efi-run` give placeholders of 64, 64 and 40 bytes.
- **Measure (2026-12-02).** With the real inputs of modus (`kernel.module`, 71 MB `boot_volume.image`, `system_key.bin`), formula writes `boot.efi` (76.3 MB debug in 0.75 s, 76.1 MB release in 1.05 s; byte-identical between clang and chibicc). In headless QEMU with OVMF, both debug and release `boot.efi` verify the Ed25519 signature and BLAKE3 hashes of all 174 entries, validate and rebase `kernel.module`, build page tables, leave firmware services, jump into the kernel, and boot the full system (SMP, root service, devices, storage, compositor, console, terminal, settings, unlock, date). Wiring `formula` into `modustool` in the modus repository is the remaining step (`ROADMAP.md`).

## The checks

- **Layouts.** For each type of modus, the size, the alignment and the offset of each field under formula equal those under Odin. The tool of modus already writes these numbers for its byte layouts; the check compares them.
- **Round trip of the syntax.** Each translated file parses with formula, and the count of declarations equals the count in Odin.
- **Behaviour.** The host tests of each translated source module pass under formula; then the machine tests of the image built by formula.
  - **Measure (2026-12-03).** `translate convert` compiles **516 / 516** non-probe packages of pinned `MODUS_SOURCE` (and **520 / 520** non-probe packages of live `kernel/src` with all collections) in both debug and `--release` modes. `translate convert-tests` rewrites `core:testing` to `std:testing` (`library/testing/`) and `expectf` to `expect` for freestanding `*_test.odin` suites: **144 / 165** freestanding translated Modus test packages (**1,109 `@(test)` procedures**, **1,166,050+ assertions**) execute and pass directly in memory under Formula. `./build/formulatool modus-tests` (wired into `./build/formulatool test`) permanently verifies 16 core Modus suites (230 `@(test)` procedures, 920,000+ assertions) across debug `clang`, debug `chibicc`, and `--release` `clang`.

## Refused forms

- **A translation by hand.** 606,633 lines of `src`, which change each day until the switch.
- **A translator in C inside the compiler** (formula reads Odin). Two front ends in the compiler, and the compiler keeps a second language after the switch.
- **A formula that reads Odin unchanged.** Then formula is Odin with another compiler, and it cannot add the context, `#run` and the build messages where they conflict with Odin.

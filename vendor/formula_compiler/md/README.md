# formula: the intent

This folder holds the intent of formula (<https://srcmd.org>). Read this file first.

## Overview

formula is a language and its compiler. The language is close to base Odin: procedures, records, closed enumerations, unions, distinct types, slices, fixed arrays, bit sets, vectors as first-class types, atomics, volatile access, integers of 128 bits, and type parameters. It adds an implicit context in the form of Jai, compile-time execution of any code, code generation, and a build program that receives the messages of the compiler during the compile.

The primary compiler in `src/` is written in pure Formula, targets x86-64 (Linux ELF64, Windows PE32+, and Modus v9 `.module`), and compiles itself to byte-for-byte fixed points in debug and `--release` modes. A zero-C Trusting-Trust seed chain in `bootstrap/` (`hex0 -> hex2 -> m0 -> proto -> bridge -> seed`) cold-starts the chain for Modus and Nix without any prior Formula binary or C compiler.

## The numbers that drive the design

- **Release self-build**: at least 1,000,000 lines per second at the median on `workhorse` with 16 threads and no compiler cache. See the [speed budget](infrastructure/speed_budget.md).
- **The first user**: the `src` of modus, originally 606,617 lines of Odin converted by the now-retired translator and now 100% native Formula ([infrastructure/translator.md](infrastructure/translator.md), "Retirement").

## The important subtleties

- **The output is the same bytes for the same inputs**, for any count of threads and any schedule. The messages of the build program arrive in waves sorted by the place in the source, never in the order of completion ([features/metaprogramming.md](features/metaprogramming.md), "The phases and the waves").
- **The build program modifies a declaration only in two windows**: before its typecheck, or in the wave of its own `Typechecked` message for a body. Later, a `#run` can have used the old form at one schedule and not at another ([features/metaprogramming.md](features/metaprogramming.md), "The modification mode").
- **A source module builds to a module, which a cache keeps by key.** The key holds the sources, the build program, the compiler, the options and each input that compile-time code read, so a hit is exact ([features/modules.md](features/modules.md)).
- **One workspace builds all of modus.** A source module is typechecked once; a procedure is generated once and placed in each output that reaches it ([infrastructure/compiler_architecture.md](infrastructure/compiler_architecture.md), "One workspace, many outputs").
- **The context costs nothing where it is not used.** It travels in `r15` only in the procedures that need it, computed on the call graph ([features/context.md](features/context.md)). The translated code of modus uses none.
- **Two modes of one pipeline.** Debug aims at the speed of the compile, release at the speed of the code. Both go through the IR, and a procedure that the IR path refuses is an internal error, not a second path ([infrastructure/compiler_architecture.md](infrastructure/compiler_architecture.md), "The two modes").
- **The report of the translator decides the language.** It counts each construct of modus before the first code of the compiler ([infrastructure/translator.md](infrastructure/translator.md)).
- **The compiler writes no format.** It gives the image of the program, and each output calls the writer of its format in `std:binary`, the writer that build programs call too. `std:binary/modus` is the one writer of the module format, and modus imports it. On Linux, an ELF wrapper maps the same module ([infrastructure/outputs.md](infrastructure/outputs.md)).
- **The layout of each type is the layout of Odin**, so the records at the borders of modus keep their bytes after the translation.
- **A seed in plain-text hexadecimal, the primary compiler in `src/`.** The seed of `bootstrap/` starts the chain from zero with no C compiler (`hex0 -> hex2 -> m0 -> proto -> bridge -> seed -> bootstrap`) and builds `build/bootstrap/stages/bootstrap` from `src/bootstrap/`, which compiles `src/driver/` to byte-for-byte fixed points (`debug-1 == debug-2` -> `build/formula-debug` and `release-1 == release-2` -> `build/formula`) ([infrastructure/bootstrap_seed.md](infrastructure/bootstrap_seed.md), [infrastructure/bootstrap.md](infrastructure/bootstrap.md), [infrastructure/selfhost.md](infrastructure/selfhost.md)).

## File Index

- [features/program_properties.md](features/program_properties.md): eight proposals for review and experiments on compilation and execution speed.
- [infrastructure/program_properties.md](infrastructure/program_properties.md): integration, analysis algorithms, state ownership and delivery gates for the eight proposals.
- [infrastructure/checked_index.md](infrastructure/checked_index.md): when a checked index cannot invoke the assertion hook.
- [features/program_properties_review.md](features/program_properties_review.md): two rounds of counterexamples and decisions for the proposals.

- [infrastructure/duplicate_procedures.md](infrastructure/duplicate_procedures.md): one procedure index across source folders and the scope of repository rules
- [features/lpf_completion_plan.md](features/lpf_completion_plan.md): negotiated completion edits and Tab order.

- [features/lpf.md](features/lpf.md): checked bindings for hover and definition queries.
- [features/lpf_execution.md](features/lpf_execution.md): execution policy for editor checks and imports.

- [features/contracts.md](features/contracts.md): declaration identity, lexical scopes and call-site diagnostics.
- [features/resource_contracts.md](features/resource_contracts.md): local ownership, cleanup and temporary results.
- [features/effect_contracts.md](features/effect_contracts.md): blocking calls and active state across direct calls.
- [features/dynamic_contracts.md](features/dynamic_contracts.md): runtime checks at callback entry.

- [features/git_tree.md](features/git_tree.md): Git commit roots, tree order and duplicate sibling names.
- [features/diagnostics.md](features/diagnostics.md): the form of a diagnostic, the lines of the source with a caret and a label, the suggestions of names and fields, and the plan of the warnings.
- [features/analyzers.md](features/analyzers.md): native rule packs, shared typed syntax, diagnostic policies and LPF edits.
- [features/command_line.md](features/command_line.md): steps 1 to 4 implemented: each command a procedure of `formula:commands` (`src/commands`) with a record of options and a reporter, the command line derived from those records by `std:command_line` (scoped flags, help, the closest name, completion), what the commands show as sinks of the trace of the compiler ([infrastructure/trace.md](infrastructure/trace.md): a live region and frames on a terminal, plain lines in a pipe, JSON lines), and `formula report`, which reduces a program that the code generator refuses; the warnings are left
- [features/recordings.md](features/recordings.md): the acceptance spec of the command line and of `std:term`: two recordings, each scene as text with its live frames, how a scene is checked, the corrections of the owner and the open points
- [features/terminal.md](features/terminal.md): steps 1 and 2 implemented: `std:term/style` (colors lowered in OKLab to what the terminal shows, blocks, wrap and cut, the display width from Unicode 17.0.0 tables read at compile time), `std:term/widgets` (spinners, progress, job lines, table, tree, diagnostic frame, diff, box) as pure procedures, `std:term/screen` (a terminal in memory that fails on a sequence it does not know), the capabilities of a terminal, a live region that the workers never wait on with its header on top, the same characters in a pipe, and the showcase; the prompts, raw input and `std:term/app` are left
- [features/language.md](features/language.md): the language: its parts, its fixed semantics, errors, memory, and what it drops from Odin
- [features/runtime_type_info.md](features/runtime_type_info.md): one descriptor for compile-time inspection and runtime formatting
- [features/formatting.md](features/formatting.md): assignment groups and spacing around loops and procedures
- [features/type_data.md](features/type_data.md): collection literals, implicit iteration, type descriptors and source migration
- [features/simplify.md](features/simplify.md): checked, opt-in rewrites of current source idioms
- [features/yield_blocks.md](features/yield_blocks.md): local computation of one element in a computed array
- [features/value_blocks.md](features/value_blocks.md): block values, conditional expressions and migration boundaries
- [features/inferred_array_literals.md](features/inferred_array_literals.md): inferred array lengths and the boundary between parsing and migration.
- [features/inferred_literals.md](features/inferred_literals.md): element types of arrays without a destination
- [features/collection_yield.md](features/collection_yield.md): computed arrays over fixed collections
- [features/field_shorthand.md](features/field_shorthand.md): field names as initializers and enum disambiguation
- [features/value_typeid.md](features/value_typeid.md): static type identity without evaluation
- [features/array_scratch.md](features/array_scratch.md): fixed storage for simultaneous updates
- [features/everyday.md](features/everyday.md): searches, updates, lifetimes, formats, change tracking and compiler evidence
- [features/composition.md](features/composition.md): collection construction, views, specialization, effects and dimensions
- [features/match.md](features/match.md): patterns in the cases of `switch`, guards, the `is` test, completeness, the lowering to a chain of tests
- [features/constructs.md](features/constructs.md): decided, not implemented: types and operators over the intrinsics: SIMD loops, volatile pointers, atomics, typed reads, saturating arithmetic.
- [features/data_oriented_constructs.md](features/data_oriented_constructs.md): next-wave data-oriented constructs: `bit_field`, `#place`, caller-scoped `#expand` `defer`, `#no_alias`, zip `for`, `@(cold)`/`#unlikely`, `#threaded switch`, compile-time `#for type_info(T).fields` with `@Note` queries, `#bake_arguments`, `#modify`, `#rel(i32)` relative pointers, typed-index slices, `#simd[auto]`, `#aosoa[N]T`, and `#pure` + `for #parallel`.
- [features/modules.md](features/modules.md): the source module and the module it builds to, the layout of a project, inclusion and imported modules, the pins of outside sources, the cache of modules by key
- [features/context.md](features/context.md): the implicit context: its fields, how it travels in a register, its cost, and the system record of modus
- [features/thread_local.md](features/thread_local.md): `@(thread_local)`: zero in each thread, the block of an executable on Linux (the stub, `CLONE_SETTLS`) and on Windows (the TLS directory)
- [features/calling_conventions.md](features/calling_conventions.md): data-driven calling conventions (`Abi_Descriptor` in the backend, future `proc #abi(Descriptor)` with structural type equality for `Preserve_All`, syscalls, interrupts, and VMs)
- [features/notes.md](features/notes.md): typed compile-time `@(...)` notes on declarations, struct fields, enum variants, and parameters for zero-cost `#run`/`#insert` codecs, CLI parsers, UI panels, and live editors
- [features/field_metadata.md](features/field_metadata.md): field locations and typed notes during a compile
- [features/metaprogramming.md](features/metaprogramming.md): `#run`, `#insert`, the build program, its messages, the waves, the place of generated code, the modification mode, determinism and the interpreter
- [features/visualiser.md](features/visualiser.md): the graphical compilation visualiser driven by `message_next`, `std:media/canvas`, pure-Formula X11 and Win32 hosts, slow mode, and headless verification
- [features/build_view.md](features/build_view.md): the interactive self-build and its workspace results
- [features/render.md](features/render.md): caller-owned offscreen frames, software blending and BGRA8 output
- [features/render_tiles.md](features/render_tiles.md): parallel software replay and tile ownership
- [features/ui.md](features/ui.md): immediate controls, focus, editing and CPU drawing for small tools
- [features/standard_library.md](features/standard_library.md): the layered, data-oriented `std:*` standard library: freestanding core (`memory`, `hash`, `strings`, `collections`, `sort`, `math`, `temporal`, `handles`, `random`, `color`, `bytes`, `output`, `path`, `testing`, `canvas`, `simd`, `utf8`, `io`, `json`, `compress` and single-codec submodules, `media/image` core and format submodules, `command_line`, `crypto` and single-algorithm submodules, `encoding`, `geometry`, `term/style`, `term/widgets`), executable formats, and portable host layer (`os`, `term`)
- [features/string_value_parameters.md](features/string_value_parameters.md): `$text: string`, a constant string as a polymorphic value parameter, a constant in the body and the signature; one table of the program deduplicates the texts for the key of an instance, and the mangled name holds a hash of the content
- [features/utf16.md](features/utf16.md): `std:text/utf16`, one UTF-16 system: encode and decode with one rule for invalid input, WTF-8 for every name (`Keep`: `std:os`, 7z, the compiler), U+FFFD for a text that must be valid UTF-8 (`Replace`, no user yet), a buffer that is too small never filled in part, a scratch on the stack for a call of Windows, and a constant `[N]u16` computed by `#run`
- [features/upgrade.md](features/upgrade.md): post-quantum Minisign 2 (`SLH-DSA-SHA2-128s`) signing in `std:crypto/minisign2` and `std:crypto/slh_dsa` and the `formula upgrade` self-updater for binary and `library/`
- [features/git_v2.md](features/git_v2.md): stateless Git v2 discovery, reference resolution and shallow fetch
- [features/git_v2_refs.md](features/git_v2_refs.md): reference prefixes, symbolic targets and cycle checks.
- [features/vendor.md](features/vendor.md): the inputs of a project, `lexicon.lex`, `pins.lex` and a committed `vendor/`, the resolution of collections through them, `std` as an input checked by `BASE_CONTRACT`, and `formula vendor` (add, update, sync, check, list, remove, hash)
- [features/program_identity.md](features/program_identity.md): steps 1 to 4 implemented: what an executable says about its program: icon, names, version and manifest as Windows resources from one record of `std:binary/pe`, with no resource compiler, in the `.rsrc` of an executable and in the `.rsrc$01` and `.rsrc$02` of an object as `cvtres` writes them; `formula build` takes them from a constant marked `@(identity)` and from its flags, and `trame:toolbox` uses it with no `.rc` or `rc.exe`; desktop entries stay in `trame:desktop`
- [features/windows_availability.md](features/windows_availability.md): implemented: the oldest Windows and the oldest Linux kernel of a program (`--os-minimum`, `target.OS_MINIMUM`), the first Windows that exports each procedure, weak imports behind `windows.available` and the guard that the checker requires, and the first Linux of each syscall and flag of the library.
- [features/tls.md](features/tls.md): pure-Formula TLS 1.3 (`std:net/tls`), SHA-384, AES-256-GCM, ECDSA P-256/P-384, RSA-PSS/PKCS1v15, full X.509 chain validation, and Linux/Windows OS CA trust stores
- [features/http_and_fibers.md](features/http_and_fibers.md): stackful fibers (`std:threads/fiber`) with Linux and Windows hardware/software fault isolation, and the hardened fiber-backed HTTP/1.1, TLS 1.3, and WebSocket client and server (`std:net/http`)
- [features/ssh.md](features/ssh.md): clean-room pure-Formula SSHv2 client (`std:net/ssh`) with `curve25519-sha256`, `ssh-ed25519`, `chacha20-poly1305@openssh.com` / `aes128-gcm@openssh.com`, strict KEX, SSH agent, and multiplexed `direct-streamlocal` / `direct-tcpip` / `session` channels
- [infrastructure/compiler_architecture.md](infrastructure/compiler_architecture.md): the pipeline, memory, interning, the check and the rules that guard the lowering, the IR, the optimisations, the backend and the rules of determinism
- [infrastructure/ir_stack_slots.md](infrastructure/ir_stack_slots.md): two slots of any size that are never live at the same time share one place in the frame: `Slot_End` at the end of each scope, then a liveness of each slot and a sweep in the register allocator, at a cost that grows with the code
- [infrastructure/ir_operand_walks.md](infrastructure/ir_operand_walks.md): operand buffer capacity, reference kinds and replacement checks.
- [infrastructure/trace.md](infrastructure/trace.md): steps 1 and 2 implemented: one trace of the compiler (spans, events, counters as facts, not displays), `std:trace` and its Chrome writer, and every reader as a sink: the reporters, JSON lines, the Chrome trace, the language provider, the recorder of the tests, `formula measure`
- [infrastructure/tests_as_code.md](infrastructure/tests_as_code.md): the test files: `@(test)` procedures with `std:testing`, `expect_trap` in a child process, error annotations on their lines with columns, spans, notes and the `fault` and `missing` marks, patterns over the IR with `formula test --write-ir`, and the rules of a test file
- [infrastructure/ir_context.md](infrastructure/ir_context.md): `push_context` and `context = value` in the IR: `Context_Set` and its restore at each exit, `Context_Default_Address`, and why no pass moves a read of the context across a change of it
- [infrastructure/ir_expressions.md](infrastructure/ir_expressions.md): the expressions that the lowering writes with existing IR (the equality of aggregates, element-wise operators, `#soa`, slice literals) and the intrinsics with several results
- [infrastructure/ir_vectors.md](infrastructure/ir_vectors.md): `#simd` vectors in the IR: one `Vector_128` for each lane type, one vector operation that the legalization of the machine computes lane by lane where it has no instruction, lane forms through a slot for the other builtins and the operators, and a vector with no IR type in memory
- [infrastructure/one_ir.md](infrastructure/one_ir.md): steps 1 to 4 implemented: one lowering to the SSA IR, read by debug and release, with no fallback since the AST backend of x86-64 is gone; step 5, `#run` on the IR, is under way, and WASM still reads the AST (step 6); the stage contracts, the plan and the measures of each step
- [infrastructure/backends.md](infrastructure/backends.md): steps 2 to 5 and 7 implemented, and step 6 but the names of the release archives: the amd64 scope of `x86_*` intrinsics and `#asm` procedures, the rules of file names and `#+build` terms, the `Machine` table of each architecture and its legalization, the product of 32-bit lanes as a sequence of the amd64 selection, the modules (the register allocator in `formula:backend` as a library of the register machines that reads its registers from the table, the selection in `formula:backend/amd64`, the encoder and the assembler in `std:arch/amd64`), the writers in `std:binary/*` with one rule of roots, `--target <os>-<arch>` with a target `linux-arm64` that stops after a verified allocation of the registers, `backend_boundary_check` with the names of the x86 registers, and the compiler as the `formula:` collection
- [infrastructure/units.md](infrastructure/units.md): the typecheck by units from the checker of today: the stable numbering of types and procedures, pending tables joined by key, waves, missing names as waits, and the layers
- [infrastructure/state_machines.md](infrastructure/state_machines.md): the tables of transitions of the unit, the workspace, the wave, the windows of modification, a run of the interpreter and the arenas
- [infrastructure/optimizer_cost.md](infrastructure/optimizer_cost.md): transformation costs, register pressure, loop choices, checker proofs and machine dependencies
- [infrastructure/speed_budget.md](infrastructure/speed_budget.md): the machine, the targets of the debug and release modes, the budget of each phase and the measures
- [infrastructure/large_procedures.md](infrastructure/large_procedures.md): built: the build of a procedure of 100,000 blocks in time and memory in proportion to it: the threading of jump-only blocks, the tests of dominance, the dominators and the liveness of the allocation
- [infrastructure/interval_splitting.md](infrastructure/interval_splitting.md): built: a value that the release scan evicts in a nested loop that it passes through splits in the IR around the loop, a store and a load, so each value keeps one location; the measure that keeps the two scans of release
- [infrastructure/outputs.md](infrastructure/outputs.md): the compiler writes no format; the writer of modus, the ELF wrapper of a module on Linux, the EFI application of the boot program, the in-memory runner of the tests
- [infrastructure/static_link.md](infrastructure/static_link.md): proposed selection and placement of Linux object files and archive members
- [infrastructure/translator.md](infrastructure/translator.md): historical design and counts of the retired Odin-to-Formula translator for modus, and the native Formula staging transition
- [infrastructure/benchmarks.md](infrastructure/benchmarks.md): the benchmarks against C, Rust and Odin: their purpose, what each program stresses, the builds of each language, the check of the results, the method (wall time, or user cycles and instructions), the results file and `bench --compare`
- [infrastructure/fuzzing.md](infrastructure/fuzzing.md): the fuzzer: a generator of valid programs with no trap and a checksum, swarm testing, the builds that must agree (debug, release, schedules, walks, `#run`, x86-64 levels, Windows under Wine), the mutants of the crash fuzzer, the signatures, the reduction with `std:lang/reduce`, the CI job and the measures
- [infrastructure/bootstrap.md](infrastructure/bootstrap.md): the move from the retired C11 seed to the zero-C Trusting-Trust chain in `bootstrap/`, the modules of modus, and the checks of the chain
- [infrastructure/bootstrap_seed.md](infrastructure/bootstrap_seed.md): zero-tool Trusting-Trust seed chain (`hex0 -> hex2 -> m0 -> proto -> bridge -> seed`) for Linux ELF64 and Windows PE32+ with W^X sections and `certutil -decodehex` cold-start
- [infrastructure/simd_dispatch.md](infrastructure/simd_dispatch.md): select a vector width at runtime and isolate each specialized procedure.
- [infrastructure/selfhost.md](infrastructure/selfhost.md): the pure-Formula compiler (`src/`), its modules, suite parity, and the debug + `--release` fixed-point bootstrap (`build/formula-debug`, `build/formula`)
- [infrastructure/documentation.md](infrastructure/documentation.md): compiler-backed doc facts (`formula docs`), lexer token spans (`formula tokens`), doc comments, runnable examples, the static reference generator, the changelog page and its feed, the newest version in the download section of the home page, and the recording of the home page
- [features/deflate_validation.md](features/deflate_validation.md): Deflate tables, history limits and zlib stream boundaries
- [features/git_pack.md](features/git_pack.md): self-contained Git packs, member boundaries and delta dependencies
- [refused_forms.md](refused_forms.md): LLVM, a C backend, QBE as it is, a garbage collector, exceptions, a second language for the build

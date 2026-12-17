# Tests as code

Status: **Implemented on 2026-12-10.** Each file of `tests/` is a test as code. The comment directives, their parser and the migration command are gone. This file describes the test files.

## Purpose

- **A test is code that the compiler checks.** A misspelled test does not compile; it never passes in silence.
- **One test system.** `@(test)` procedures with `std:testing` replace the comment directives; a file no longer mixes two systems.
- **Only what code cannot state stays as data, next to what it describes**: the errors that a file must give sit on their lines, and the patterns over the IR or the machine code of a procedure sit above it.
- **Each test runs on each system that can run its code.** No check depends on a Linux system call in a generated harness.

## The directives that this replaced

Measured on 2026-12-09 over `tests/` and `tests/language/`: 1,292 `// run:` lines in 297 files, 129 `// error:`, 64 `// code:`, 38 `// host:`, 13 `// trap:`, 9 `// fault:`. The runner reads them with string operations and pastes them into a generated harness:

- A misspelled directive (`// rnu:`) checks nothing, and the compiler never checks the text of a directive: its error points into the harness.
- `// error: L:C` and `at procedure:line` name line numbers that move when a line is inserted above.
- `// trap:` ends its process with a Linux system call, so it runs on Linux only.
- `// code:` checks only that its procedure exists; the bytes that some files state are stale (`bytes_copy` in `tests/intrinsics_kernel.fm`).
- `@(test)` with `std:testing` is a second system next to the directives.

## Decisions

| Today | Becomes |
|---|---|
| `// run: f() == 7` | A `@(test)` procedure: `testing.expect_value(t, f(), 7)`, the procedure of `std:testing` that exists. No second name for it. |
| `// trap: f(5) "message" at p:10` | `testing.expect_trap(t, proc() { _ = f(5) }, "message", testing.place_below(#location(p), 2))`: the place is a `Source_Place` value, two lines below the declaration of `p`. |
| `// error: 4:18: message` | An annotation on the line of the error: ``x := nope // expected-error: `nope` is not declared``. |
| `// fault: why` | An attribute: `@(test, fault = "why")`; in a negative test, `// expected-error: text, fault: why` on an error of today that must go and `// expected-error: text, missing: why` on an error that must exist and is missing today. |
| `// code: name` | Deleted. A property of the code is checked on `formula ir`. |
| `// host: linux` | `#+build linux`, which the language has. |

- **`formula test` builds the file, runs its `@(test)` procedures, and compares the errors with the annotations.** A file whose check must fail runs no test. Each file runs in debug, then in release; `--mode debug` or `--mode release` picks one. Its IR patterns name their modes, so the first run checks them all.
- **The files of a folder run as parallel jobs** (decided on 2026-12-10: the run of `tests/` took 3 min 03 s, file after file, while 16 threads waited). A job is one file in one mode: it checks and builds the harness on one thread, then runs its program. A pool of workers, as many as `--threads`, takes the jobs in the order of the folder, the modes of a file one after the other. A test file is small, so a compile on 16 threads barely ran faster than on one; 16 files at once use the 16 threads.
  - **Each worker has its arena**, reserved once and reset after each job, and its own record of the run (`Test_Run`): the mode, the output, the reasons, the counts. The compiler holds no state outside its `Program`, so two compiles in one process share nothing that they write.
  - **Only the main thread records into the trace.** A worker posts each job that starts and ends; the main thread records the start of a file at its first job and its end at its last, so the sinks see one writer.
  - **The output is the same in each run.** The terminal shows each file as it ends, above the region, which names the oldest file that runs and how many run. The plain and the JSON forms write the files in the order of the folder: a file that ends before one above it waits. The summary, the failures, the known faults and the slowest files read the files in the order of the folder.
  - **What the parallel run showed.** A run on 16 workers first took 5 min 57 s, 33 minutes of it in the kernel: `fork` from a large process with many threads, now `vfork` in `std:os`. Then each worker spent most of its time zeroing: the harness of a file was the second `Program` of its arena, and its tables of 1.3 GB were zeroed whole; `program_create` now gives the pages back first (`os.arena_discard`), and the harness checks only what its entry reaches (`demand_driven`, as a build). Then three files failed to start with `ETXTBSY`, which `std:os` retries. After them, `tests/` takes 28 s, with 4 min 12 s of CPU (3 min 45 s before).
  - **The time of a file is the sum of its modes**, as before, so the slowest files name the files that cost the most, whatever ran beside them.
  - Refused: **a process for each file** (`formula test <file>` in a child). It isolates the files, but the result of a file would come back as text to parse, and the harness and the patterns already run in this process. Refused: **one job for both modes of a file**: the file of 8 s then bounds the run with both its modes.- **A trap runs in a child process.** The harness starts the test executable again through `std:os` with the filter of tests that exists (`FORMULA_TEST_FILTER`) and a mode that runs one `expect_trap` body. The child installs the handler of the context, which reports the message and the place to the parent and ends the child. The parent compares them with the expectation. So a trap works on each system that `std:os` supports, and a missing call of the handler is a failure, not a pass.
- **The expected place of a trap is a value, not text, that moves with the code.** `Source_Place` names the procedure, the file and the line of the check. `#location(p)` gives the place of the declaration of `p` (the form of Odin), and `testing.place_below(#location(p), n)` the line `n` lines below it, in `p`: a line added elsewhere in the file moves nothing. A `#location` at the line of the check would change the procedure under test (decided by the owner on 2026-12-09).
- **An error annotation sits on the line of the error.** `// expected-error: text` matches an error of that line whose message contains the text. A line `// ^` just below gives the column when the column matters: the `^` stands under it. Each error of the check needs an annotation, and each annotation needs its error: an extra error fails the file, as a missing one does. Form of `clang -verify` and of the UI tests of `rustc`. A warning has its own annotation, `// expected-warning: text`, of the same form: each warning of the check needs one, and an annotation matches a diagnostic of its own severity only (decided on 2026-12-10, [../features/diagnostics.md](../features/diagnostics.md), "Warnings"). A file with warnings and no error compares them with their annotations, then runs its patterns and its tests: a program with a warning builds and runs.
- **The runner reads the path of its command once, as the loader names the file** (`path_normalize`, at the start of `command_test`): `./tests/a.fm`, `tests//a.fm`, `tests/b/../a.fm` and `tests\a.fm` are `tests/a.fm`, the path of the errors with which the annotations compare. Before 2026-12-10 each annotation of a file named so was missing, and under Wine `formula.exe test tests\error_import.fm` failed (`tests/test_runner_paths.fm`).
- **`fault` names a known fault of the compiler.** On a test procedure, `@(test, fault = "why")`: the test must fail; the runner prints the reason and counts it as passed; when the test passes, the runner fails until the attribute goes. On an annotation, `fault` and `missing` describe the output of today exactly ("Error annotations" below). The reason names its entry in `ROADMAP.md`.
- **A property of the code is checked on the IR, with patterns.** Where a property matters (no XMM register under `--no-simd`, a bounds check that release removes), the file states patterns over the IR of one procedure, in the order of the output, with a negative form, as FileCheck does. `formula test --write-ir` writes the current output into the expectations, for a change that the author reviews. Machine bytes are no stable fact: no test compares them.
- **A property of the selection is checked on the machine code, with assembly patterns** (decided by the owner on 2026-12-10, in the form of the `asmcheck` tests of Go). The IR after the allocator does not show what the selection makes of it: a compare that reads its memory operand, a loop whose test moved to its end, an extension that the selection drops. The patterns read the text of the decoder of `std:arch/amd64`, not bytes: `cmp r11d, [r10 + r8 * 4]` names the property and holds whatever the offsets of the procedure.
- **The migration was one mechanical step.** `formulatool migrate_tests` rewrote 430 files (2026-12-09 and 2026-12-10): 1,434 `run` lines into `expect_value`, 44 `trap` lines into `expect_trap`, 154 `error` lines into annotations at the place that the check gave, 43 `host` lines into `#+build linux`, 9 `fault` lines into marks; it deleted 64 `code` lines. A person placed what it named, and a script compared each old file with its new form: the same values, messages, places and columns. The command went with the directive parser.

## The form of a test file

### `std:testing`

- **`expect_trap(t, body: proc[..](), message: string, place: Source_Place = {}) -> bool`** (`library/testing/trap.fm`). The body is a closure, so it can read the locals of the test. The parent compares `message` exactly, and each field of `place` that is not zero: `procedure`, `line`, `file`, `column`. `testing.place_below(#location(divide), 1)` checks the procedure, the file and the line of the check, as `at divide:11` did, and moves with the code; a zero place checks the message only.
- **`place_below(declaration, lines) -> Source_Place`**: the place `lines` lines below `declaration`, with its file and procedure and no column.
- **`Test_Case` and `run_tests(tests, quiet)`** (`library/testing/runner.fm`): the loop of a test executable. It installs the heap allocator, the temporary allocator and a handler that prints a failed check, applies `FORMULA_TEST_FILTER` (a test runs when its name holds the text), runs each test with a fresh `T`, and prints `FAIL name: message (file:line)` for each failure and `PASS p FAIL f TOTAL t` unless `quiet`.
- **`T` holds the name of its test and counts the calls of `expect_trap`.** A child process gets `FORMULA_TEST_FILTER=<name>` and `FORMULA_TEST_TRAP=<n>`: it runs only the test of that exact name, from its start, and the call number `n` of `expect_trap` installs the handler and runs the body. The calls before `n` return at once; they ran in children of their own.
- **The report of a child is on its standard output**: `\nformula-trap <message bytes> <file bytes> <procedure bytes> <line> <column>\n` then the three strings, `\nformula-trap-none\n` when the body returns, `\nformula-trap-missing\n` when the child never reaches its call. The parent reads the last marker, so text that the body writes before it does not count. No report means a trap with no call of the handler: the parent writes the standard error of the child and fails.

### The harness

- **`formula test` and `formula build --test` build one harness** (`src/driver/test_harness.fm`): the list of the `@(test)` procedures of the first module as `testing.Test_Case` values, a wrapper of the form `proc(^T)` for a test of another form, and an entry that returns `testing.run_tests`. The loop lives in `std:testing`, which the compiler checks, not in generated text.
- **`@(test, fault = "why")`**: the parser keeps no value of a key that it does not know, so the harness reads the string literal from the tokens between the start of the declaration and its name. A fault test that fails prints `known fault: name: why` and counts as passed; one that passes fails.

### Error annotations

`std:testing/annotations` reads the comments of a test file and the output of a check, and compares them; `formula test` runs it and reports the result (`src/commands/test_code.fm`). The runner runs a test executable with its standard output and its standard error in one file, reads its line `PASS p FAIL f TOTAL t` for the count of its checks and its `known fault:` lines for the reasons, and shows the rest under the failure of the file ([../features/command_line.md](../features/command_line.md), "Steps 3 and 4 as built"). A test of the module gives it outputs that the compiler does not give yet, such as notes (`tests/testing_annotations.fm`).

```
	count := totl_count(values) // expected-error: `totl_count` is not declared
	//       ^~~~~~~~~
	// expected-note: help: did you mean `total_count`?
#assert(1 == 2) // expected-error: #assert condition failed, column: 1
	return a[0] // expected-error: `a` is not declared, column: 9, fault: a declaration whose value fails declares no name
M :: map[int]int // expected-error: formula has no map type, missing: why // expected-error: expected `::`, `:=`, or `:` in declaration, line: +1, column: 1, fault: why
```

- **An annotation is `expected-error: text[, line: ±N][, column: N][, fault: why | , missing: why]`**, in this order, or `expected-warning:` with the same attributes. It starts a comment, or a part of a comment after `//`: `y /= 0 // expected-error: a // expected-error: b`. A part that starts with neither is a remark, so a comment of the line can follow the annotations. The reason comes last, so it may hold any text.
- **`, line: +1` names the line below, `, line: -2` two lines above**: for an error on a line that cannot hold a comment, as the end of the file (`tests/error_map.fm`) or a place that a fault gives in a string (`tests/error_insert.fm`). The offset moves with the code, as the annotation does.
- **The runner reads the comments from the tokens of the lexer**: a string that holds `// expected-error:` states nothing.
- **The column**: the `k`-th caret line below a line gives the column of its `k`-th annotation; `^~~~` also gives the span, the bytes that the underline of the error covers. `, column: N` gives a column that a caret cannot reach: the `//` takes two bytes, so a caret stands at column 3 or more. A column counts bytes from 1, as the errors of the compiler do, so a tab is one column.
- **A note**: `// expected-note: label: text` on a comment-only line right after the line of its error, its caret lines, or another expected note, belongs to the first annotation of that line. The label is `help`, `note` or `expected`, the labels of [../features/diagnostics.md](../features/diagnostics.md); the runner reads the notes of an error as its indented `label: text` lines. A named note must match a note of that error, with the same label and a text that holds it; a note that no annotation names is free. Messages name code between backticks.
- **Refused forms fail the file before its check**: an annotation on a line of its own (it can match no error), a comment that starts with `expected-` and is not `expected-error:`, `expected-warning:` or `expected-note:`, a caret line or a note that follows no annotated line, a caret line after a note, a comment that starts like a directive of the old form (`run:`, `trap:`, `error:`, `code:`, `host:`, `fault:`), which would check nothing in silence, a caret line and `, column:` on one annotation, `fault` and `missing` on one annotation, a line offset with no sign, an unknown label, an annotation, a note or a reason with no text.
- **Warnings belong to the module under test.** A dependency can have the same warning in hundreds of
  callers. Check it when testing its own source. Limit warnings before collecting diagnostics so imported
  warnings cannot crowd out a local error or its notes. Errors in imported files still require annotations.
- **An error in another file needs its annotation in that file**: the runner reads the annotations of each file that an error names (`tests/imports/mixed/b.fm` for `tests/error_import_name.fm`). A check that fails with no annotation anywhere prints its whole output.
- **An error with no place** matches an annotation of any line that states no column; an annotation with a column states a place (`tests/error_import_missing.fm`).
- **An error at a file with no line**, `path: error: message`, as a fault of the name of a file that the loader does not read, matches an annotation of any line of that file that states no column (`tests/error_file_name_tags.fm`). The expectation stands in the file that the error is about, as for an error in another file.
- **Each annotation describes the output of today exactly**, so a regression in a file with a known fault shows:
  - a plain annotation: an error that must exist, and exists today;
  - `, fault: why`: an error that exists today and must go (a second error, a wrong message, a wrong place);
  - `, missing: why`: an error that must exist and is missing today: the error that the fault should give.
- **The verdict of a file with marks.** Its errors must be the plain and the `fault` annotations, one to one, with their places, columns, spans and notes: the runner reports the file as a known fault with the reasons, and counts it as passed. When its errors are the plain and the `missing` annotations, the fault is fixed: the runner fails and says to remove the marks and the line of `ROADMAP.md`. Any other output fails the file as a regression, with its difference from the output of today. A file with a mark is a known fault.
- **The fixed output is tried first.** A note that no annotation names is free, so a `fault` annotation of an error whose fix only adds a note matches the fixed error too; the `missing` annotation names the note, so the fixed output is the one that matches it (`tests/error_help.fm`).
- **To read the fixed form of a file, remove the `fault` annotations and the `, missing:` marks**: what stays is the output that the compiler must give. A missing error in another file (`tests/data/waiting_root.fm`) counts once an error names that file, as each annotation of another file does.

### Patterns over the IR

```
// ir: = Trap "division by zero"
// ir release not: = Add v0 v0
// ir release: = Load v0 {{.*}}flags=1
procedure :: proc(...) {
```

- **A block of patterns describes the declaration below it**, after comment and attribute lines. Each pattern is `// ir[ debug| release][ not]: text`; `ir:` reads both modes.
- **The debug IR is the IR as lowered; the release IR is the IR after the passes, with the registers and the slots of the allocator**: the first and the last part of `formula ir --release`. The runner lowers the procedure itself, in each test run, whatever the mode of the run.
- **A positive pattern holds in a line after the line of the previous positive pattern; a negative pattern holds in no line between the two positive patterns around it**, or to the end. `{{.*}}` matches any text, as in FileCheck. A value number (`v12`) is a fact of the output: a pattern that must not depend on it uses `{{.*}}`.
- **`formula test --write-ir <file>` replaces each block whose patterns are positive and on consecutive lines with one `// ir debug:` or `// ir release:` line for each line of the current IR**, in the modes that the block names. A block with a negative pattern states a property that a person writes: the command keeps it and says so.
- **A file may hold only patterns**: it then runs no executable.

### Patterns over the machine code

```
// asm release: cmp r11d, [r10 + r8 * 4]
// asm release not: jmp
// asm release: ret
// asm: call helper
procedure :: proc(...) {
```

- **Each pattern is `// asm[ debug| release][ not]: text`**, in the block of the declaration below, with the rules of the IR patterns: the order, the negative form, `{{.*}}`. The IR patterns and the assembly patterns of one procedure are two blocks, and each reads its own text.
- **The text is the disassembly of the procedure in an image of the program**, which `codegen.compile_workspace_image` writes once for each mode that a pattern names, after the IR patterns. One line is one instruction, `0012: mov rax, rcx`: its offset from the start of the procedure, then its text in the syntax of `#asm` without the `%` of the registers ([backends.md](backends.md), "The modules"). A jump inside the procedure names the offset of its target, a call or a jump to another procedure its name.
- **A failed pattern prints the disassembly of the procedure**, as an IR pattern prints the IR.
- **A pattern names the instructions that matter, not the registers that the allocator picked**, unless the register is the property: `cmp {{.*}}, [{{.*}}]` states that the compare reads memory. A pattern that names registers changes with the allocator.
- **`--write-ir` keeps the assembly patterns**: their text is the property that an author states, not a copy of the output.
- **`formula code` still prints bytes.** Its disassembly cost 11.8 % more instructions for each run (`tests/release_loops.fm`, `--release`, 1,252 M to 1,400 M), most of it in the writes of `strings.Builder`, and the check of `--threads 1 == 16` runs it twice for each file of `tests/` (measured on 2026-12-10).

### `#+build`

- **The runner reads the tags of the file of the test against the system that runs it.** A file whose tags exclude the system tests nothing there and counts as passed, as a file of a module that its tags exclude.
- **The tags of a test file are its `#+build` lines, not its name.** A file named on the command line builds whatever its name says (`tests/explicit_file_windows.fm`), so a test that only amd64 runs takes `#+build amd64` ([backends.md](backends.md), "x86 intrinsics need a scope that only amd64 builds").
- **A `#+build` line with an unknown term goes on to the check**, whose loader reports the term at its place (`tests/error_build_term.fm`).

## Rules of a test file

- **A file that states no test fails.** With no `@(test)` procedure, no annotation and no pattern, a file checks nothing; until 2026-12-09 the runner passed such a file, and eight files of `tests/` had a `main` that nothing ran.
- **`FORMULA_TEST_BIN`** names, in the environment of a test program, the compiler that runs the tests. A test of the compiler itself (`fmt_test`, `avx512_test`, `lpf_provider_test`, `debug_info_test`, `test_runner_forms`, `context_without_allocator`) runs that compiler, not a build of another tree.
- **A test writes in folders of its own** (`os.make_directory_temp`), never at a fixed path: the two modes of a file run at the same time, and so do the runs of other worktrees on one machine.
- **A test that runs builds or measures the machine shares it** with the other jobs: it must pass with 16 other jobs beside it. A bound of time in a test only ends a hang.
- **A test whose result depends on the scheduler of the machine is opt-in**, in `tests/stress/`, which the suite does not run: a litmus test of memory order needs two threads that run at the same time, and a loaded machine with more threads than processors gives it no such time (`tests/stress/store_buffer_litmus.fm` passed the bound of 120 s on a CI runner on 2026-12-10). The property that such a test shows has a test of its own in `tests/` that reads the code: `tests/atomic_store_fence.fm` checks the `mfence` after a sequentially consistent store. Run them with `formula test tests/stress`.
- **The place of an error is a fact that the test checks.** A test that points at the wrong token checks a wrong behaviour: before its annotation changes, the place must be the construct that the test is about.
- **Machine bytes are no stable fact** (decision of the owner, 2026-12-09). The old files held byte lists in `// code: name:` and `// release code:` lines, which the runner never compared: each of the 14 files named bytes that the compiler no longer gave. A property of the code is a pattern over the IR, or a pattern over the disassembly that names the instructions of the property.
- **A negative test checks each error.** Until 2026-12-09 the old `// error:` passed on the first error of any kind, and 50 of the 80 negative tests no longer produced their error. A test that the compiler fails for a reason of the compiler is a fault, which its marks keep visible, not a stale text to accept.
- **A known fault stays in `tests/`.** A test that does not run is forgotten; a file with `fault` and `missing` marks runs each time and says when its fault is gone.

## Reusing an executable

Only an explicit `formula test --cache always` can skip emission. Both checks, annotations and IR comparisons still run.
Key the executable after checking the generated harness. Include its exact source, the file root, compiler identity,
target, mode, options and the checked program content. Never use a build manifest to skip reading the current inputs.
Skip programs with compile-time execution or generation directives, resources, used vendor pins, workspaces or diagnostics.
Only the loader knows which files are source inputs. A leading angle bracket can be part of a real file name.
Do not publish linked images. An unreadable entry fails verification. Only an absent entry can initialize the cache.
Keep qualification runs independent. Check the stored image digest before restoring it to the normal job path.
With `--cache verify`, emit and compare before running. The executable record holds compiler output only.
Only the separate [closed suite experiment](program_properties.md#5-test-reuse-explain-eligibility-without-suppressing-a-run) can record a complete success.
The child still sees the current environment, filter and files. A failed test can reuse the same code and fail again.

## Explaining test reuse

`formula test --explain-reuse` reports each file and mode in folder order. It always runs the same jobs.
Read the checked entry and test table from the generated program. Resolve the runner and wrappers through checked call targets.
Report three parts: the harness graph, resolved table rows and a dependency graph for each resolved test root.
The table proves which procedures the normal runner dispatch can select. It does not resolve cleanup or trap child callbacks.
List checked `@(init)` declarations apart from the runner and tests. Declaration order does not establish startup order.
The native entry stub and implicit operations remain outside the proof.
Count listed rows from the table and executed tests from the runner summary.
Use the normal runner's nonempty `FORMULA_TEST_FILTER` substring to select test rows for detail.
Match the name in the table, since a wrapper name does not select a test. Keep original row numbers.

Walk checked bodies in breadth-first order. Count each concrete procedure once per root, including recursive procedures.
Retain the first incoming call edge to show a shortest witness path. Abbreviate long paths and print a shared witness once per image.
Each fact or gap count records observations in that root's walk, including repeated sites reached through different default omissions.
Source paths show one witness per category and root. Sharing a witness across roots does not reduce their counts.
Bound work per graph and per image. Charge local callback proof, default lookup and scalar proof against the traversal budgets.
Report syntax nodes visited and the total work charged separately. A cut callback proof supplies no local bindings.
Build detail sections in a fixed byte buffer. If a section does not fit, omit it and all later details.
Tell the reader to focus the report with `FORMULA_TEST_FILTER` if a test row is missing.
Keep the init, table and runner counts. Use a byte offset when a source has no line index.
Report explicit state access, verified host APIs and foreign, assembly or syscall boundaries as facts.
An API fact describes a reachable call site, not a call that ran or an input that it consumed.
Keep gaps separate from facts. Use the checked effect resolver to follow direct calls and proven indirect calls.
A mutable procedure slot does not prove a call target, even with a known initial value.
Resolve arguments and omitted defaults from the checked call signature. A proven target can have a different signature.
Walk each omitted default in the file that declares it.
Skip immediate literal defaults in the dependency report.
Count each remaining default field once per first omission site in each checked body.
Distinguish referenced globals without a source initializer, literal scalar initializers and direct procedure relocations.
The absence of a source initializer does not establish the bytes in the image.
Other initial data remains unclassified. Compile-time inputs and the relocated image are outside this source walk.

A separate scalar proof covers a restricted set of checked integer and boolean operations with private locals.
Assignments to these locals do not imply shared state. Check both operands of compound assignments.
Keep writes through references outside this proof. A successful scalar proof does not close the test image.
Accept a resolved scalar `testing.expect_value` as an expectation boundary only as a stand-alone statement that discards its result.
Prove both value arguments in the scalar subset.
The test state and the reporting code remain outside that proof.
The dependency graph still follows the actual expectation body. No root classification grants permission to skip an image.
Write the evidence outside the program arena before the worker resets it. Copy the report into the mode result before the next job.
A missing summary leaves the invocation count unknown. A job without an image has no result to reuse.
See [the storage gate](program_properties.md#5-test-reuse-explain-eligibility-without-suppressing-a-run).

## Why the harness has a separate check

The source check owns the annotations, the IR and assembly patterns, and the ordered list of checked tests.
The harness check adds the generated declarations and runs with the policy of a build.
If a test does not import `std:testing`, the harness adds its module and dependencies.

Adding the harness before the source check changes name resolution. A source reference to `__fm_test_main` can lose its undeclared-name error.
Reading only the source declarations also misses tests from an active `#if` branch or from `#insert`.

A trial registered and checked the generated declarations after the source check. It ran the selected tests but accepted an invalid import.
To reproduce the difference, import a local helper with an unread variable and set `formula_diagnostic.all.severity = error` for the helper.
The source check limits warnings to the root. The harness check rejects the helper with `A0001`.
The trial omitted that error because it reused the source check and checked only the new declarations.

Keep the two checks until a shared pipeline preserves both diagnostic policies, import discovery and compile-time execution.
A test can reach `#run` through an import such as the CRC table builders in `std:hash`.
`std:testing` now reaches only `std:hash/fnv` through collections.

All jobs of one command can share syntax in a bounded cache. A loader reads each file before looking in the cache.
It uses the parse only when the path and every byte match, even if the file metadata did not change.
Each check owns its syntax nodes, annotations, and decisions. The cache keeps read-only snapshots and outlives the workers.
On a miss, the loader parses normally and publishes a copy of the successful parse before checking.
Publishing holds the cache lock. Parsing and copying nodes on a hit run outside the lock.
If the file changes or the cache fills, the loader can parse without adding a snapshot.
The harness still discovers its own imports, checks its own build tags, and checks diagnostics with the build policy.
The worker gives the compiler pages back after emission, before it starts the test program.

## Subtleties

- **A test imports `std:os` through `std:testing`.** To exercise hosted defaults without `std:os`, `tests/context_without_allocator.fm` compiles and runs `tests/data/allocation_without_os.fm` separately.
- **A child runs its test from the start.** The code before the call of `expect_trap` runs again in the child; a test whose code before the call depends on the state of another process is wrong in this form.
- **A migrated negative test states each error of today.** The old runner accepted extra errors; the migration annotates them and names each one for review. The cascade `undeclared identifier` after a failed declaration (`tests/error_array_literal_index.fm`, `tests/error_array_literal_overflow.fm`) was a fault of the checker, with a `fault` annotation, until the checker declared the name of a failed declaration (2026-12-09). In a file with a `// fault:` line, the migration writes the old lines that the check gives as plain annotations, the others as `missing`, and each other error of today as a `fault` at its exact place.
- **The tests that measure a program with no import** (`tests/bss_tail_layout.fm`, `tests/c_ffi_elf_and_imports.fm`, `tests/pe_coff_object.fm`) build `tests/data/arithmetic_program.fm` in a workspace: `arithmetic.fm` imports `std:testing`, so its output is larger than 64 KiB and has the foreign procedures of `std:os`, which on Windows are the procedures of kernel32.dll.

## Rules that wait for patterns

A mutation of each rule below passes every test file in debug and in release (review of 2026-12-09), and no run test can tell. Each rule says why in a comment at its code; the patterns over the IR are their first tests.

- **SROA keeps a slot with a volatile `Zero`** (`sroa_promote`, `src/ir/opt_sroa.fm`). `#secure secret = {}` of a local leaves a volatile `Zero` of its slot in the release IR. Tested: `sum_then_clear` in `tests/ir_rules_without_run.fm`; the mutation that promotes the slot fails it.
- **A volatile load stays, and takes no value from an earlier access of its place.** Tested: `unused_volatile_load` and `volatile_twice` in `tests/ir_rules_without_run.fm`; the mutation that forwards a volatile load fails it.
- **`x = v` on an `Atomic(T)` is a volatile store and a fence.** Tested: `store_then_load` in `tests/ir_rules_without_run.fm`; the mutation that drops the fence fails it.
- **A constant divisor other than 0 and -1 has no check.** Tested: `divide` and `divide_by_constant` in `tests/division_checks.fm`, which replace `ir_expectations_test` of `formulatool`.
- **A call that takes its result slot as an argument makes the slot escape** (`slot_event_of`, `src/backend/stack_slots.fm`). Still waits: no source gives that form today ([ir_stack_slots.md](ir_stack_slots.md)), so its test needs IR that the test writes, or a lowering that gives the form.
- **A call into the base of a larger slot writes a part of it** (`slot_event_of` with `Register_Convention.call_result_bytes`). Still waits: `formula ir` prints a slot as `slotN[size]`, not its place in the frame, so no pattern sees two slots that share a place. The printer must show the place of each slot first.

## Open

- **A line inserted inside the procedure of a check, above the check, still moves the expectation.** `place_below` counts from the declaration; only a mark at the line of the check would follow such a line, and a mark changes the code under test.
- **A `@(test, fault)` test that traps ends the run of its file.** A fault test writes its trap with `expect_trap`.

## Refused

- **Keep the directives and check their syntax.** The runner would still paste text into a harness, the line numbers would still move, and the two systems would stay.
- **Error expectations in a separate file** (`.stderr` of the UI tests of `rustc`). The expectation then sits away from the line that it describes, and a blessed file accepts an error that nobody read.
- **Compare machine bytes.** Each change of the selector or of the allocator breaks them without a fault.
- **A trap handler that each test writes.** One file could then test one trap only, and a missing call of the handler looks like a pass.
- **The loop of the tests as generated text.** The harness of `formula build --test` held its loop, its filter and its handler as text in the driver; a fault there showed as an error in a file that nobody reads. The loop is `testing.run_tests` now.
- **Patterns as typed notes on the procedure** (`@(Ir_Pattern{...})`). The compiler would check them, but the runner would read compile-time values of notes, and `--write-ir` would rewrite expressions. A comment block is data that the runner checks: an unknown form fails the file.
- **A fault that excuses the errors of its line, or of its whole file, as the old `// fault:` line did.** A regression in such a file hid.
- **A fault annotation that states the right error, and must fail to match** (the form of the first version). A second error that must not exist has no right error to state, and any output that differs passed.
- **A fault annotation outside the comparison, with the file a known fault while its other annotations do not match** (the form of the second version). A file with a fault then passed for any output that differed from the correct one, so a new regression in it hid. Each annotation now describes today: `fault`, `missing` and plain.
- **A literal line for the place of a trap** (`{procedure = "p", line = 11}`, the form of round 1). Adding one line of IR patterns above `tests/division_checks.fm` moved 15 of them.

## Steps

1. `testing.expect_trap` and the child process of the harness, through `std:os`, on Linux and Windows. Done; the runs of today are on Linux, and the Windows path of `std:os` has not run a trap test yet.
2. The error annotations (with the column, the span and the notes), `fault` on `@(test)`, `fault` and `missing` on annotations, and the patterns over the IR. Done.
3. The migration of `tests/`, then the removal of the directive parser from `src/driver/test_runner.fm` and of the migration command. Done on 2026-12-10.

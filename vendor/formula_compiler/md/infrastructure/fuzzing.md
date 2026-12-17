# Fuzzing

## Purpose

The fuzzer finds the faults of the compiler that the tests miss: a program that two builds compute differently, a crash, an internal error, a build that never ends, and output bytes that depend on the schedule. The faults that hurt before it came from real code (the modules of modus), the real platform (the Windows job of CI) and reviews; the fuzzer of before ran one fixed shape of program and found none in 2,000 cases. Run it with `./build/formulatool fuzz [--count N] [--seed S] [--seconds N]`.

The design follows Csmith and YARPGen, which find miscompiles in GCC and LLVM with random programs free of undefined behaviour, compared across compilers and levels. formula has one compiler, so the fuzzer compares the ways that this compiler builds one program.

## The generator

`tools/formulatool/src/commands/fuzz/generator.fm` writes the text of a program from a seed (`fuzz.program_generate`). The program is valid, ends, traps nowhere, and prints a checksum of its state.

- **Safe by construction, not by filter.** An index is a constant under the length or `uint(e) % N`; a divisor is `(e & 0x3F) + 1`; each loop counts to a constant; a recursion counts a constant depth down; a pointer points to a local that outlives it; a slice cuts a local array inside its bounds. The rest has one meaning in the language: integers wrap, and a shift by the width or more gives 0 or the sign ([../features/language.md](../features/language.md), "Semantics"). So a run that traps is a fault of the compiler, as is a checksum that differs.
- **A call with an effect is a statement.** The order of evaluation of operands is not part of the language, so an operand calls only a pure procedure: one that reads its parameters and the globals and writes no global. A procedure with an effect writes globals and returns two results into new locals.
- **Each operator has an operand that holds a variable.** The checker folds an operator of constants with the rules of untyped constants: a result out of the range of its type is an error of the check, not a wrap. A literal stays in the range of its type, and a bit_field field gets a variable, never a constant past its width.
- **The checksum** mixes each integer that each variable holds at the end of `entry` (each field, element, lane and variant), the globals and the atomic counters. A procedure with an effect mixes its locals into the global `checksum` before it returns. `main` prints 16 hexadecimal digits; with `-D FUZZ_COMPILE_TIME=true`, it prints `#run entry()`, which the interpreter computed during the build.
- **The parts of the language** are integers of each width and sign (128 bits too), records passed by value, arrays, slices, `#soa`, `bit_field`, a union and `switch` on its variant, `#simd` vectors of 128, 256 and 512 bits, loops of four forms with `break` and `continue`, `if` chains, dense and sparse `switch`, `&&`, `||`, ternaries, procedures with up to 10 parameters (past the registers of both conventions), recursion, `defer`, procedure values, atomics, `overflow_*`, the bit intrinsics, `min` and `max`, early returns, the bytes of strings, named constants, and bit sets.
- **A named constant stands where a literal can** (the part `constants`, added on 2026-12-11). Each one is an expression of literals and of the untyped constants before it, with `+ - * & | ~`, shifts by a count under 64, `/` and `%` by 1 to 16, unary `-` and `~`; some take a type that their value fits. The generator computes the exact value on `i128`, with the rules of untyped constants (a division that truncates toward zero, a shift to the right that keeps the sign), and keeps its magnitude under 2^100 (`CONSTANT_BOUND`). A leaf names a constant only when its value fits the type of the place, since the checker refuses one that does not fit. Reason: no part folded constants of the checker, so the fault of 64-bit folding of untyped constants (`0xFFFFFFFFFFFFFFFF > 0` false) showed only through `#run`.
- **A set constant stands where a set can** (the part `sets`, added on 2026-12-11). The type `Set` is a `bit_set` of a range, or of an enumeration of up to 8 sparse members, some with values under 0; on `u8`, `u16`, `u32`, `u64` or `u128`, which it names, or on the integer that the span of its elements gives. Each set constant is an expression of literals and of the set constants before it, with `+ | - &~ & ~` and `~`; one operand of an operator can be a literal with no type (`X - {.M0}`). The generator computes the elements of each constant, and an `#assert` compares them with the fold of the checker, so a fold that is wrong in every build still fails the build; some constants assert their `card` and an element `in` them too. A local or a global takes a constant alone (`s := SET_1`, `g: Set = SET_1`), a literal or a set expression. Statements assign sets with `=` and each compound operator; conditions test `in`, `not_in`, equality and inclusion; an integer reads `card` or the bits of a set (`transmute`); the checksum reads the bits of each set or each of its elements (`for element in s`). An element that the run computes is `low + int(uint(e) % count)`, always in the range. Reason: a constant of a set over `u128` had no value, so a local that it initialized was dropped with no error (found by the agent of the backends), and a constant with a literal with no type had no value for a smaller set; no part generated sets.
- **Swarm testing** (Groce et al., ISSTA 2012). Each seed turns each part on with a chance of one half and writes the list under the header of the program. Programs differ more than with one mix of parts, and a fault of one part stops only the programs that use it. Measured on seeds 1 to 30: with every part on, 21 programs met the fault of `&~` on 128-bit integers, so no other oracle ran on them; with swarm, 8.
- **A cost model** bounds the work of `entry`: each statement costs the product of the trips of the loops around it, and a call costs the estimate of its procedure. A call or a loop that passes `COST_BUDGET` is not written, so the interpreter of `#run` ends each program in well under a second.

## The oracles

Each case builds the program in each way that the host allows, all at the same time, then runs each output that prints a checksum:

| Build | Must give |
| --- | --- |
| debug | the reference checksum |
| `--release` (`--threads 16 --schedule-seed 1`) | the same checksum |
| `--release --threads 1` | the same bytes as `--release` |
| `--release --list-walks` | the same bytes as `--release` |
| `-D FUZZ_COMPILE_TIME=true` (`#run entry()`) | the same checksum |
| `--release --cpu x86-64-v3`, `x86-64-v4` | the same checksum, when the processor runs the level and the system saves its registers: `cpuid` and `xgetbv` (`std:simd.host_levels`), on Linux and on Windows (`tests/fuzz_host_levels.fm`) |
| `--release --target windows` under Wine | the same checksum, when `wine` is on the path of a Linux host |

A build that exits with 1 and says "Your code is not the cause" is an internal error; another exit code is a crash; a build past `FUZZ_BUILD_SECONDS` is a hang. A generated program that the compiler refuses is a finding too (class `refusal`): the generator or the checker is wrong.

## The mutants

The crash fuzzer stays in each case. It mutates the generated program or a file of `tests/` or `tests/language/`: one to four times, it deletes, doubles or replaces a token, or a subtree of the syntax when the text parses (`std:lang/lexer`, `std:lang/parser`). It builds the mutant as an object file (`--emit obj`), so a test file with no `main` reaches the code generator. The compiler may refuse a mutant; a crash, a hang or an internal error is a finding.

- **A mutant with `#run` that passes the time bound is not a hang.** The interpreter stops `#run` code only at its step limit (`CT_MAX_STEPS`, 2^32 steps), which an empty loop reaches after 738 s. A mutation that removes the step of a loop of `#run` code makes such a loop, so the fuzzer counts these mutants apart ("slow #run mutants") and reports no finding.

## Findings

- **A signature** names a finding: its class, and the line of the compiler that stopped (internal error), the build and its exit code (crash), the build and its error with `_` for each name (refusal), or the two builds that differ (miscompile, determinism). A fault that each build of a case meets is one finding.
- **Reduction.** The fuzzer reduces the first three findings of each signature with `std:lang/reduce`, the delta debugging of `formula report` ([../features/command_line.md](../features/command_line.md), "Step 5"): the case keeps the finding while its declarations and statements go, its operations become operands, its calls `0`, and its `if` and `for` statements their blocks. Each try builds the case in the two builds of the finding at the same time; most candidates fail the check, in about 20 ms. Three reduced cases show whether a signature has one cause; the other findings of the signature keep their case and their seed.
- **A reduction has a bound of 2,000 tries and 300 s**, and keeps the smallest case so far. A mutant of seed 1521 made the compiler crash after 7 to 41 s, so each try waited that long; before the bound of time, its reduction held a run for 39 minutes.
- **What a reduction keeps.** A miscompile is kept only while both builds print a well-formed checksum that differs (or the second traps, when it trapped first). A refusal is kept only while a build that accepted the case still accepts it. For both, the end of the program, from `FUZZ_COMPILE_TIME` to `main`, stays as the generator wrote it, but for its empty lines. Measured: without that rule, the reduction of a miscompile of `#run` ended at `#run 0`, and that of a refusal of `#run` at a `main` that names an undeclared `write_checksum`; both compared two other things.
- **A second finding of one program** starts its reduction from the reduced case of the first, when that case shows it too. The three findings of seed 20 (`#run`, x86-64-v3 and v4 against debug) had one cause, and the second and third reductions took 96 tries instead of 1,160.
- **The record.** `build/fuzz/findings/<seed>-<class>[-mutant]/` holds `case.fm`, `reduced.fm` and `README.md`, with the seed, the command that replays the case (`fuzz --seed S --count 1`), and the commands that show it. A run starts with an empty folder, and ends with `formulatool: fuzz found N faults of the compiler` and the code 1 when it found one.
- **Replay.** A seed gives one program, one mutant and one choice of builds on a host, so `--seed S --count N` replays a run. `--seconds` is read between cases, so a run passes it by its last case and that case's reductions.
## CI

The job `fuzz` of `.github/workflows/ci.yml` runs on Linux for `--seconds 240`, in the dev shell `.#fuzz`, which adds Wine, so the Windows output of each program runs too. Its first seed is `run_number * 1,000,000`: each run of CI explores new programs, and a run never reaches the seeds of the next one. On a finding it fails and uploads `build/fuzz/findings` as the artifact `fuzz-findings`. The job `fuzz-windows` runs the same command for 240 s on the Windows runner, from `run_number * 1,000,000 + 500,000`, with the compiler built for Windows and run there: a fault of the host shows there only, as the start module of 61ea1b4 did. The budget: on 2026-12-10 the job `linux` took 4 min 15 s and the job `windows` 6 min, and the bootstrap 25 s on Linux and 12 s on Windows; a fuzz job of 240 s ends before the job `windows`, so CI takes no longer when it finds nothing. A finding makes it longer by its reductions, about 90 s each on the machine of the owner and at most 300 s. Each fuzz job builds `formulatool` with `stage2` of the seed, then the chain through `formulatool build`, which writes the record of its sources, so `fuzz` takes that compiler with no second build ([selfhost.md](selfhost.md), "A compiler of build/selfhost records its sources").

## Measures

On the machine of the owner (16 threads, avx512f), with stage3_release:

- A generated program has 200 to 550 lines. Its builds take 0.2 to 0.7 s each; `--threads 1` is the slowest. A case builds them at the same time, so one case with no finding takes about 0.5 s: a run of 632 s made 40 cases and spent 611 s in 9 reductions. The reductions set the pace while the compiler has faults that a quarter of the programs meet; with none, a run of 240 s makes some 400 cases.
- The slowest of 120 builds of 40 generated programs (`--threads 1 --release`, `#run`, `--list-walks`) took 2.1 s, and the slowest build of a file of `tests/` as an object, eight at a time, 3.1 s (`tests/bss_tail_layout.fm`); `FUZZ_BUILD_SECONDS` is 30. The slowest run of a generated program took 47 ms; `FUZZ_RUN_SECONDS` is 10.
- Wine starts a Windows program in 40 to 80 ms once its server runs; its first start in a new prefix took 11.7 s (`FUZZ_WINE_FIRST_SECONDS` is 120).
- The interpreter of `#run` runs a loop of 200,000 trips of one statement in 0.15 to 0.28 s, which sets `COST_BUDGET`.
- The step limit of `#run` stops an empty loop after 738 s.
- A reduction of a generated program of 387 lines (seed 20) ends at 26 to 41 lines in about 1,200 tries and 90 s; with the bound of 600 tries of the first version, it stopped at 95 lines.
- The runs of 2026-12-10, all oracles, compiler of 90c42c2: 36 minutes and 522 programs (seeds 1000 to 1521), then 10 minutes and 40 programs from seed 3000. They found 10 faults: 5 internal errors (`&~` and `&~=` on 128-bit integers, the address of a literal, a conversion with no argument, and a procedure that nothing reaches compiled only for Windows), 3 miscompiles (globals read in `#run` after a call, `count_leading_zeros` of a negative narrow integer on the baseline, a `u32` from an `i32` converted back), a refusal of `#run` (a `defer` of a callee run in the scope of its caller) and a crash (a call with no result as an operand); no difference of determinism, and no hang.

## Refused forms

- **Coverage-guided fuzzing (libFuzzer, AFL).** It needs an instrumented compiler and an external runtime, and its corpus depends on the run. Its strength is the parser, which the mutants already reach; a miscompile needs a valid program, which random bytes rarely are.
- **Undefined behaviour filtered at run time** (programs with any operation, kept when a sanitizer finds nothing). formula has no undefined behaviour, but a trap in both builds would hide a miscompile behind it, and each discarded program costs its builds.
- **One mix of parts.** Measured above: a single fault of one part stopped two thirds of the programs.
- **A compiler to compare with.** The fuzzer of before compared clang and chibicc builds of the C compiler; the compiler is in formula now, and each way of one compiler to build a program is an oracle.
- **A reduction of each finding.** A run on a fault that most programs meet would spend its time in reductions of one cause.

## Standard library fuzzing (`fuzz-stdlib`)

`./build/formulatool fuzz-stdlib [--count N] [--seed S] [--only <target>] [--list] [--release]` tests the untrusted-input boundaries of `library/` (`std:encoding/*`, `std:compress/*`, `std:archive/*`, `std:media/*`, `std:binary/*`, `std:net/*`, `std:text/*`, `std:lang/*`, `std:crypto/minisign2`, and `std:devenv/lpf/wire`) against crashes, traps, out-of-bounds accesses, memory bombs, and round-trip mismatches.

- **Isolated child runner.** `formulatool` compiles `tools/formulatool/src/fuzz_stdlib_runner` into `build/fuzz_stdlib/runner[.exe]` (debug mode by default so all runtime checks fire, plus `runner-release[.exe]` with `--release`) and runs each target in a separate child process with a monotonic timeout. A trap or timeout cannot abort `formulatool` or hide later targets.
- **Deterministic per-case PRNG and bounded arenas.** Each `(target_index, seed)` initializes a SplitMix64 state so `--only <target> --seed S --count 1` replays the exact byte sequence independently of batch size. Each case runs inside a fixed 512 KiB `memory.Arena` reset between cases, which bounds decompression and allocation bombs while exercising out-of-memory error paths.
- **Four input strategies (`seed % 4`).** Strategy 0 produces uniform random bytes biased toward short and power-of-two boundary lengths; Strategy 1 emits delimiter- and nesting-heavy UTF-8/ASCII structures; Strategy 2 prefixes real per-format magic headers with mutated payloads; Strategy 3 builds valid inputs or format skeletons, verifies round-trip invariants (`decode(encode(x)) == x`), and then mutates the valid bytes.
- **Bisection and findings.** When a batch fails or times out, `formulatool` binary-searches `[low, high)` to isolate the exact failing seed, replays that seed with `--dump` (writing the raw bytes before invoking the parser), and records `build/fuzz_stdlib/findings/<target>-<seed>.bin` and `.txt` with the replay command.

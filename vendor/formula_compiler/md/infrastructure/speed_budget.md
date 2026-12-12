# The speed budget

## Purpose

This file gives the plan values of the time of each phase, so that each layer of the compiler is measured against a number. A plan value is replaced by a measure when the code of its phase exists.

## The machine

The development machine: Intel Xeon E-2388G, 8 cores and 16 threads, 3.2 GHz base, up to 5.1 GHz on one core, AVX-512. The plan takes 4.5 GHz on all cores, and 9 effective cores for 16 threads (8 cores and a gain of the second thread of each core of about 12%; to measure).

## Two modes, two targets

One compiler, one pipeline and one IR give two modes ([compiler_architecture.md](compiler_architecture.md), "The two modes"). Each mode has its own target, because one build cannot reach both: the speed of the compile and the speed of the code pull the budget in opposite directions.

| Mode | What it is for | Goal | Floor |
|---|---|---|---|
| Debug | Each build of a developer, the tests | 1,000,000 lines per second | 300,000 lines per second |
| Release | The image that ships, the measure runs | 300,000 lines per second, code at most 1.5 times the time of LLVM | Code at most 1.5 times the time of LLVM on each measure run, and no missed frame budget |

- **The wall time** goes from the reading of the sources to the written outputs, with debug information.
- **A line** is a line of the source that is not empty and not only a comment. The measure gives both counts.
- **The corpus of the targets** is the `src` of modus, 606,617 lines (2026-11-30): about 0.6 s in debug at the goal, about 2 s in release.
- **Why 1,000,000 lines per second is a debug target.** The figure of Jai is the figure of its own backend, which does not optimise. Optimising compilers run at about 10,000 to 100,000 lines per second on one core: LLVM `-O2` at the low end, the Go compiler at the high end. The release mode of formula aims at the high end of that range, not past it.

## The budget per line

At 1,000,000 lines per second, 9 effective cores and a serial part of 5% give 0.95 s × 9 cores for 1,000,000 lines: 8.5 µs, so about 38,000 cycles, of the time of one core for each line.

| Phase | Debug (cycles per line) | Release (cycles per line) | Note |
|---|---|---|---|
| Read and lex | 150 | 150 | About 5 cycles for each byte; a line has about 30 bytes |
| Parse | 400 | 400 | About 6 tokens and 4 nodes for each line |
| Collect and typecheck | 3,000 | 3,000 | Includes the interning of names and types, and the instances |
| `#run` and the build program | 1,000 | 1,000 | An average: zero for most source modules |
| Lower to SSA | 1,500 | 1,500 | Includes the folding at construction |
| Optimisations | 0 | 25,000 | [compiler_architecture.md](compiler_architecture.md), "The optimisations"; inlining makes more code for each phase after it |
| Instruction selection | 1,500 | 4,000 | Release: on the inlined code |
| Register allocation | 1,500 | 12,000 | Debug: no splitting; release: splitting and hints |
| Encode | 800 | 1,200 | |
| Debug facts | 800 | 1,200 | Lines, types and variables |
| Place and write | 300 | 300 | Serial for each output, parallel between outputs |
| **Total** | **10,950** | **49,750** | |
| **Lines per second on one core** | **about 410,000** | **about 90,000** | |

- **Debug** uses less than a third of the 38,000 cycles: the goal holds with a parallel speedup of 3. The floor holds on one core.
- **Release** at 90,000 lines per second on one core and a speedup of 6 gives about 540,000 lines per second: the goal of 300,000 has a margin of 1.8.

## Measured

**2026-12-02, the scalar core, memory types, unions, polymorphism, floats and source modules** (commit c508440). The measure ran on one thread. The compiler was built by clang `-O2`. The corpus is the corpus of `./build/formulatool measure`: 1,000,000 lines, 5,076,922 tokens and 3,769,229 nodes, which give 9,153,837 bytes of code. The figures are the best of the runs. The machine had other work, with a load of 20 to 35 on 16 threads, and a run under that load takes 2 to 4 times as long.

| Phase | Plan (ns per line at 4.5 GHz) | Time | Lines per second | ns per line | Measure against plan |
|---|---|---|---|---|---|
| Lex | 33 | 129 ms | 7,741,440 | 129 | 3.9 times |
| Parse | 89 | 189 ms | 5,278,124 | 189 | 2.1 times |
| Collect and typecheck | 667 | 481 ms | 2,078,452 | 481 | 0.7 times |
| Lower, select, allocate, encode | 1,178 | 573 ms | 1,745,427 | 573 | 0.5 times |
| **Lex to code** | **2,067** | **1,373 ms** | **728,497** | **1,373** | **0.7 times** |

- **The debug goal is 1,000,000 lines per second, and one thread gives 728,497.** With the parallel speedup of 3 that the budget takes, the goal holds. The work by threads does not exist yet, so the goal is not measured yet.
- **The plan for one core was about 410,000 lines per second.** The measure is 1.8 times that plan, because the backend makes no debug facts yet and there is no `#run` yet.
- **The lexer was 3.9 times over its plan**, which passes the limit of two times in "The rules": it read one byte at a time, and it found a keyword by a loop over all keywords. On 2026-12-02 it scans names and line comments 8 bytes at a time and finds a keyword by a switch on its first byte: the best run gives 81 ms, 81 ns per line, 2.5 times the plan. The rest of the work is in `ROADMAP.md`.
- **The parser is 2.1 times over its plan.** Read its cause before new work on the parser.
- The corpus has few float, polymorphic and imported forms, so those parts are not in the measure yet.

**2026-12-03, after the work on the arenas** (commit after 4e03846). Measured with the same corpus, at a host load of 70 to 150, as the best of 4 runs.

| Phase | Time | Lines per second |
|---|---|---|
| Lex | 74 ms | 13,595,259 |
| Parse | 190 ms | 5,262,223 |
| Check | 287 ms | 3,489,468 |
| Lower, select, allocate, encode | 450 ms | 2,223,495 |
| **Lex to code** | **1,000 ms** | **1,000,092** |

- **One thread reaches the debug goal of 1,000,000 lines per second.** The parallel compiler is then a margin, not the way to the goal.
- **The cause of the gain was the zeroing of reused memory.** A push in a scratch arena zeroes the bytes that an earlier push touched. The tables of each procedure were large (an IR of 256 values, a table of 1,024 definitions), and their zeroing was 20% of the time. The first sizes are now small, and the arrays of the IR, which their writer fills, are not zeroed. An integer literal also divided by its base on 128 bits at each digit (16% of the time); it now takes a path of 64 bits.
- **2026-12-02, the lexer under its plan.** First-byte `switch` dispatch, 8-byte SWAR scanning for horizontal whitespace and quoted strings, inline keyword comparison, skipping `lex_chunked` on one thread, and removing the `token_ends` array (rescanning token end offsets on demand in `token_end`) brought the lexer from 45.9 ms to 22.8 ms on one thread (22.8 ns per line, 43.8 million lines per second, about 103 cycles per line at 4.5 GHz — under the 150-cycle budget) and 10.3 ms across threads (97 million lines per second). Total single-thread compile (`lex to generate`) reached 558 ms (1.79 million lines per second).

**2026-12-05, self-hosted pure-Formula compiler (`src/`, Phase 1 single-thread compile speed).** Measured with `stage3_release` (single-threaded, compiled by itself with `--release`) before vs after adding the demand-paged `Arena.touched` high-water mark (`arena_make_zeroed` / `arena_trim_uninitialized`), 8-byte SWAR lexer + inline-word keyword switch, O(1) open-addressed structural type and polymorphic-instance hash tables, per-file import slices, uninitialized `Body_Checker` / active-range `Regalloc_State` resets, inline `encoder.fm` fast paths, and pointer-based AST/type/symbol traversal (best of 3 runs on Linux):

| Target | Lines | Mode | Before (`v0.6.3`) | After (Phase 1) | Speedup |
|---|---|---|---|---|---|
| `gui_toolkit/examples/showcase` | 263,126 | Debug (`--emit obj`) | 2,827.8 ms | 963.1 ms | 2.94× |
| `gui_toolkit/examples/showcase` | 263,126 | Release (`--emit obj`) | 2,988.8 ms | 1,195.5 ms | 2.50× |
| `gui_toolkit/examples/designer` | 280,527 | Windows Release (`--emit obj`) | 3,128.2 ms | 1,228.1 ms | 2.55× |
| `src/driver` (self-host) | 70,696 | Debug | 403.0 ms | 216.4 ms | 1.86× |
| `src/driver` (self-host) | 70,696 | Release | 495.8 ms | 277.6 ms | 1.79× |

- On `src/driver` (70.7k lines), single-thread debug throughput rose from 176k to 329k lines/s (`init`: 35.6 ms -> 27 µs; `lex`: 51.3 ms -> 22.0 ms at 3.21M l/s; `check`: 156.7 ms -> 72.0 ms at 982k l/s; `generate`: 105.1 ms -> 84.1 ms).
- On `examples/showcase` (263.1k lines, 32.7k types, 34.3k symbols, 3.55k imports, 5.74k poly instances), `check` dropped from 1,933.6 ms to 468.9 ms (4.12×) and `lex` dropped from 186.9 ms to 80.0 ms (3.29M l/s).

**2026-12-06, Compile Speed Overhaul + Runtime Speed Waves 1 & 2 (`stage3_release`, modular `src/`).** Measured after parallel Pass 4, chunked intra-file lex/parse, SWAR line tables, dynamic symbol tables, demand-driven checking, content-hashed build cache, out-of-line cold bounds stubs, register internal ABI, SSA indirect calls & 128-bit ops, loop/dominator BCE, alias disambiguation, loop unrolling, LCSSA RA splitting, and `--cpu=x86-64-v3` (AVX2, FMA3, BMI1/BMI2, POPCNT/LZCNT/TZCNT):

| Target | Lines | Mode | Threads | Time | Throughput |
|---|---|---|---|---|---|
| `src/driver` | 115,367 | Debug (cold) | 1 | 207.4 ms | 556,159 l/s |
| `src/driver` | 115,367 | Debug (cold) | 16 | 70.6 ms | 1,634,768 l/s |
| `src/driver` | 115,367 | Debug (warm cache) | 16 | 6.48 ms | — |
| `src/driver` | 115,367 | `--release` (cold) | 1 | 1,226.3 ms | 94,075 l/s |
| `src/driver` | 115,367 | `--release` (cold) | 16 | 264.9 ms | 435,471 l/s |
| `build/corpus.fm` | 1,000,054 | Debug (`measure`) | 16 | 246.3 ms | 4,060,920 l/s |

- Both debug (1.63M l/s on `src/driver`, 4.06M l/s on 1M-line corpus) and `--release` (435k l/s on `src/driver`) exceed the speed budget targets (1,000,000 l/s debug, 300,000 l/s release).
- Runtime speed across all 27 C-matched benchmarks in `benchmarks/` (best of 5 runs, exact checksum parity on 27/27):
  - **Formula `--release` (x86-64-v1) vs `clang -O2 -mno-avx -mno-fma`**: geometric mean **1.113×** (max 1.329× on `words`, beating clang on `simd_scan` 0.740×, `nqueens` 0.872×, `trees` 0.877×, `matmul` 0.990×).
  - **Formula `--release --cpu=x86-64-v3` vs `clang -O2 -march=x86-64-v3`**: geometric mean **1.115×** (max 1.284× on `sroa_alias`, every benchmark well below the 1.5× floor; beating clang on `trees` 0.882× and `nqueens` 0.922×; within 2–9% on `nbody` 1.022×, `sha256` 1.037×, `matmul` 1.053×, `graph_dijkstra` 1.061×, `fannkuch` 1.064×, `sort` 1.066×, `mandelbrot` 1.073×, `interp` 1.084×, `regpressure` 1.088×, `simd_scan` 1.088×).
  - **`--cpu=x86-64-v3` speedup over baseline**: geometric mean **1.060×** across all 27 benchmarks (`matmul` 1.34×, `simd_scan` 1.31×, `nbody` 1.26×, `regpressure` 1.24×, `bitpack` 1.10×, `spectral` 1.10×, `bigint_mul` 1.09×, `ecs_soa` 1.07×, `mandelbrot` 1.06×, `sha256` 1.06×).

## The measures

- **`lines per second`** of a whole build of a corpus in each mode, and the time of each phase from the message `Complete`. The corpora: a generated corpus of 1,000,000 lines with the mix of declarations of modus; the translated `src` of modus when it exists.
- **The time of each phase on one thread**, so a loss of the parallel split does not hide a slow phase.
- **The parallel speedup**: the time on 1 thread divided by the time on 16 threads.
- **The code**: the measure runs of `modustool screenshots` on the image built by formula in release and on the image built by LLVM, the same day on the same machine.
- **The memory**: the peak of committed memory of a build of modus. Plan value: under 4 GiB.

## The rules

- **Measure, do not guess.** Each figure of this file is a plan value until its phase exists. The first measure of a phase replaces its row, with the date and the corpus.
- **Measure with an optimised build** of the compiler (`-O2` of clang, and the build of chibicc, separately). Iterate with a fast build of the compiler.
- **A loss is read to its cause.** A phase that goes past two times its row is a fault of design to read before new work on that phase.

## Where the risk is

- **The release optimisations and the allocator** are 75% of the release budget, and the speed of the code depends on them. If the code is past 1.5 times LLVM, the passes grow; their cost is then measured against the margin of 1.8.
- **The growth of inlining** is the largest unknown of the release row: each phase after it works on the inlined code. Its factor is the first measure of the release mode.
- **chibicc** keeps each value on the stack. A compiler built by chibicc runs several times slower than the one built by clang. That build serves the chain of the bootstrap only; its speed is a measure, not a target.

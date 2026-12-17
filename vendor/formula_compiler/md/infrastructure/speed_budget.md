# The speed budget

## Purpose

Use the release self-build to decide whether a change meets the speed target.
Keep historical estimates separate from measured results.

## Release self-build gate

The reference is `workhorse`: Linux, Intel Xeon E-2388G, eight cores and 16 hardware threads.
The floor is **1,000,000 physical source lines per second** for a complete release self-build with the compiler cache disabled.
Use a release compiler built from the same revision. Run from the repository root with a distinct output path.

```sh
./build/formula measure src/driver --release --threads 16 --format json -q
./build/formula build src/driver --release --threads 16 --cache never \
  --format json -q -o build/formula-rebuilt
cmp build/formula build/formula-rebuilt
```

Take `lines` from the separate `measure` result and `ms` from the `build` result. Do not time `measure` instead of the full build.
The line count comes from `source_line_count` in `src/commands/report.fm`.
That count includes blank lines and comments in loaded original files. The limit in milliseconds is the count divided by 1,000.
Report absolute time on unchanged inputs too. Adding source lines cannot demonstrate a speedup.

Follow the [release measurement](../../../site/notes/speed-release.html) for comparisons.
Use a quiet machine, warm the system with 120 builds and alternate order across 80 pairs.
Compare both compilers on identical inputs against their respective reference outputs.
Check each compiler against its own source separately. Report the full median, last 24 median and count meeting the floor.
The full median decides the gate. Report sustained drift separately. A noisy result needs another controlled comparison before claiming a gain.

On 2026-12-16, 231,860 lines took 229 ms at the median. Only 57 of 80 builds met the floor.
The last 24 took 234.8 ms at the median. This is a historical result, not a budget for extra work.
Keep the Modus code quality goal: at most 1.5 times LLVM's execution time on the comparison workloads.

## Call-site hover at 91c30ffc

Compare with `749b764b` on workhorse. The zero-C bootstrap, both Linux fixed points, documentation and all 43 test steps passed.
The release image has SHA-256 `6813bdccffefc227ddee24321bc88d72757625733da43f16b9cef5a4ca303986`.
The common input uses the reference source and library, which both compilers understand.
Both compilers use their matching library for their own self-build. Disable the compiler cache for every build.

### Elapsed time

Alternate compiler order. Use CPU 4 for one thread. Use all hardware threads for 16.
Discard two warm-up pairs per row. For each 16-thread release compiler row, discard 60 warm-up pairs instead.
Compare every compiler output with its own single-thread reference and every single-file object with the original reference.
The common compiler rows use the same source. Self-build rows include the difference in source size.

| Input | Mode | Threads | Reference (ms) | Candidate (ms) | Faster pairs |
|---|---|---:|---:|---:|---:|
| Self-build | release | 16 | 235.00 | 237.75 | 17/80 |
| Common compiler | release | 16 | 245.05 | 244.65 | 43/80 |
| Self-build | debug | 1 | 651.85 | 658.70 | 2/8 |
| Self-build | release | 1 | 1159.70 | 1179.30 | 1/8 |
| Self-build | debug | 16 | 184.90 | 185.80 | 3/8 |
| Single file | debug | 1 | 1016.75 | 987.65 | 8/8 |
| Single file | release | 1 | 1121.55 | 1109.80 | 6/8 |
| Single file | debug | 16 | 303.85 | 301.45 | 6/8 |
| Single file | release | 16 | 319.55 | 317.75 | 4/8 |

The candidate compiled 248,198 lines in 237.75 ms at the median: **1,043,945 lines/s**.
Of 80 builds, 63 met the 248.198 ms limit. The last 24 took 246.65 ms at the median.
The reference compiled 245,593 lines in 235.00 ms at the median.
On identical compiler sources the median paired difference was 0.65 ms in favor of the candidate.
The single-file debug and release builds improved at one thread. At 16 threads neither row establishes a consistent gain.
Every measured and warm-up output matched its reference, including 80 single-file objects.
A previous series at `c52d654a` overlapped application suites. Both compiler medians exceeded one second.
Use the isolated series above for the gate.

The CFG and SROA changes at `c52d654a` reduced instructions from 10,466,853,884 to 10,449,872,532 in one comparison with `1e31835c`.
Both built the same source on CPU 4 in release mode. The outputs were identical.
The first back edge supplies a dominance proof for loop construction. The member list also serves as the work queue.
SROA rejects slots passed directly to calls before scanning the other instructions.

## Property integration at 1e31835c

Compare the Linux amd64 release compilers at `749b764b` and `1e31835c` on workhorse.
The reference predates the filesystem attributes. Use its source and library for the common input.
Use each compiler's own library for its self-build. Disable the compilation cache.
The Linux release image has SHA-256 `369e37ffe4fc54b03ea081a9ff714ea5de51d501c4981f65056244fdff9a5902`.
The native Windows release fixed point has SHA-256 `904504edd147b7b96186090f06efbb4f09142f7564423e6b342b6efe30f77193`.

### Instructions on identical inputs

Pin one thread to CPU 4. Count user instructions with `perf stat`.
Build the 1,000,308-line single file with `--emit obj` to include all 230,769 procedures.
The following counts are millions of instructions from a single pair per row. They do not measure elapsed time.

| Input | Mode | Reference | Candidate | Change |
|---|---|---:|---:|---:|
| Compiler | debug | 6159.15 | 6145.01 | -0.23% |
| Compiler | release | 10289.44 | 10279.60 | -0.10% |
| Single file | debug | 10626.86 | 10502.63 | -1.17% |
| Single file | release | 11814.67 | 11690.89 | -1.05% |

Both single-file objects and the debug compiler matched byte for byte.
The release compiler differed. It rebuilt the original release fixed point on the next pass.
All 32 release benchmark binaries matched the reference. All 32 outputs matched C.

The single-file profile attributed 5.54% of sampled cycles to `register_allocate`.
Most procedures need no floating-point register mask. Skip both mask walks when no interval uses this register class.
Combining the two walks removed 116.31 million instructions in the isolated release comparison.

For A2012, alternate four pairs of checks with and without `-Warena-use-after-reset`.
The reference medians were 2244.47 million instructions disabled and 2272.82 million enabled.
The candidate medians were 2241.63 and 2255.04 million respectively.
The incremental cost fell from 28.35 to 13.41 million instructions. The total enabled cost fell by 0.78%.
All 31 JSON diagnostics from the reference arena fixture matched, including their locations.

### Rejected instruction selection at 7e79a805

Two amd64 folds removed instructions. One compared a byte directly in memory. The other reused a dead register for a rotation.
All 32 results matched C. Only the BFS and ChaCha20 binaries changed.
An initial five pairs showed no cycle reduction. Repeat on CPU 15 with 13 stack offsets, from 0 to 192 bytes in steps of 16.
Use the benchmark tool's empty environment and disabled address randomization. Reverse program order on alternate rounds.
The table gives median user instructions and cycles in millions. Compare with `749b764b`.

| Program | Instructions before | Instructions after | Cycles before | Cycles after | C cycles | Faster pairs |
|---|---:|---:|---:|---:|---:|---:|
| BFS | 1356.23 | 1310.09 | 1223.75 | 1233.96 | 1018.48 | 5/13 |
| ChaCha20 | 1808.81 | 1735.41 | 666.03 | 669.58 | 547.42 | 3/13 |
| JSON scan | 566.20 | 566.20 | 195.75 | 194.79 | 157.27 | 9/13 |

The unchanged JSON binary illustrates the variation in cycles alone.
Neither fold demonstrated a cycle saving. Keep the semantic tests and remove both folds.
An independent attempt to share the JSON delimiter mask caused a spill and raised the instruction count by 0.22%.

## Property integration at 242958bb

Compare `fe90b2c2` and `242958bb` on workhorse. Use the same candidate sources and library, with `--cache never`.
The release image has SHA-256 `82d7b245231eb9862e1362b3f5c6a6f70eb8985a9029a525e716380aeb0634e2`.
The zero-C bootstrap, both fixed points, documentation checks and all 43 test steps passed.
All 32 release benchmark binaries matched the reference byte for byte. All 32 outputs matched C.
This comparison establishes no change in generated benchmark code.

### Cost of the arena analysis

The repository enables A2012 through `.editorconfig`. Omitting the flag does not disable the rule on `src/driver`.
Use `perf stat -e instructions:u` on CPU 4 with `check --threads 1 -q src/driver`.
Alternate compiler order across four runs per configuration. Compare the medians in millions of user instructions.

| Compiler | `-Wno-arena-use-after-reset` | `-Warena-use-after-reset` | Difference |
|---|---:|---:|---:|
| Reference | 2245.73 | 2274.20 | 28.47 |
| Branch analysis at `5c14063a` | 2242.10 | 2298.63 | 56.53 |
| With release-site filter | 2242.10 | 2255.27 | 13.17 |

Branch analysis copied facts even when no statement could release storage.
A bounded scan now checks for an eligible release before tracking views.
The filter reduced the incremental cost by 76.7% and the whole check by 1.89% relative to the unfiltered branch analysis.
The arena test produced the same 43 JSON diagnostics, including all locations.

### Full builds

Use two warm-up pairs and eight measured pairs per row, except for the release self-build with 16 threads.
For that row, warm up with 120 builds and keep 80 alternating pairs. Pin one-thread runs to CPU 4.
Compare each compiler image with that compiler's single-thread output. Compare corpus objects with the earlier reference for each mode.
A first pass overlapped GUI tests and builds. Its release self-build medians were 307.50 and 298.90 ms.
The repeat started before the other builds resumed. The release self-build passed the median gate.
The last 24 builds show rising contention. The other rows also include concurrent builds and do not establish a speedup.

| Input | Mode | Threads | Reference (ms) | Candidate (ms) | Faster pairs |
|---|---|---:|---:|---:|---:|
| Compiler | debug | 1 | 1815.15 | 2032.65 | 4/8 |
| Compiler | release | 1 | 1557.95 | 1984.35 | 4/8 |
| Compiler | debug | 16 | 186.60 | 190.35 | 4/8 |
| Compiler | release | 16 | 237.20 | 237.90 | 46/80 |
| Single file | debug | 1 | 1059.40 | 1041.30 | 5/8 |
| Single file | release | 1 | 2331.85 | 1844.20 | 5/8 |
| Single file | debug | 16 | 368.80 | 362.75 | 5/8 |
| Single file | release | 16 | 418.55 | 442.95 | 4/8 |

All 280 release builds with 16 threads matched their respective single-thread images.
On 245,851 lines the candidate reached **1,033,422 lines/s**. Of 80 builds, 58 met the 245.851 ms limit.
The last 24 took 245.00 ms at the median. The median paired saving was 0.80 ms.
All 80 single-file objects matched their respective references.

## Compiler and runtime comparison at eaf694c6

On 2026-12-17, compare the release compiler at `435d0614` with `eaf694c6` on workhorse.
Only review text changed between the reference and the branch point at `fb28f216`.
The candidate passed the debug and release fixed points, documentation checks and all 43 test steps.
The release image has SHA-256 `43a0d76b2b50cbb54dd50e8ed7c7b0fccb6216e75f475195a9270ba4e68fcaf1`.

Use the candidate source and library for both compilers. Pass `--cache never --format json -q`.
Alternate the order of each pair. Use CPU 4 for one thread. Use all hardware threads for 16.
Read the result event, not the process launch time. Compare each image with that compiler's single-thread output.
For the 1,000,308-line single file, use `build build/corpus.fm --emit obj` to emit all 230,769 procedures.
All 80 objects matched the original reference in their mode. A build from one entry point skips most procedures.

The first run overlapped other builds. Times below are medians in milliseconds after two warm-up pairs and eight measured pairs.
The last column counts pairs in which the candidate was faster.

| Input | Mode | Threads | Reference | Candidate | Wins |
|---|---|---:|---:|---:|---:|
| Compiler | debug | 1 | 677.80 | 655.40 | 5/8 |
| Compiler | release | 1 | 1188.15 | 1211.00 | 4/8 |
| Compiler | debug | 16 | 190.85 | 184.55 | 6/8 |
| Single file | debug | 1 | 1032.40 | 1005.35 | 6/8 |
| Single file | release | 1 | 1190.55 | 1126.85 | 8/8 |
| Single file | debug | 16 | 371.00 | 340.65 | 6/8 |
| Single file | release | 16 | 406.45 | 340.85 | 7/8 |

For the release compiler at 16 threads, discard 120 builds and keep 80 pairs.
Under contention the reference took 315.45 ms and the candidate took 331.55 ms. No candidate build met the floor.
The last 24 had a median of 362.70 ms. The candidate won 45 pairs.
A repeat during Tower's Linux tests took 306.25 and 292.30 ms respectively. Again no candidate build met the floor.

After Tower exited, repeat the same 280 builds on the same 244,556 lines.
All 280 images matched their respective one-thread references. The candidate matched its own executable.
The reference took 244.10 ms at the median. The candidate took **242.00 ms (1,010,562 lines/s)**.
It won 56 of 80 pairs, with a median paired saving of 2.10 ms.
The last 24 had a median of 242.05 ms. Of 80 builds, 60 met the 244.556 ms limit.

### Generated code

Run `nix develop --offline .#bench -c ./build/formulatool bench --cycles --runs 5` on each revision.
All 32 results matched. The geometric mean of Formula cycles divided by Clang 18 cycles went from 1.0471 to 1.0512.
The two runs do not establish an overall speedup. Formula instructions fell 0.69% on the geometric mean.
Of 32 Formula binaries, 25 were byte-identical. Even the unchanged `simd_scan` took 59% more cycles, against 58% more for C.

Repeat the seven changed binaries and two unchanged controls on CPU 15.
Use nine rounds per program, reversing the reference, candidate and C order on alternate rounds.
Use the same stack offsets as the tool, from 0 to 128 bytes in steps of 16. Check each result against C.
These are median user cycles in millions. Changes refer to the reference Formula compiler.

| Program | Reference | Candidate | Clang | Cycles | Instructions | Wins |
|---|---:|---:|---:|---:|---:|---:|
| `chacha20` | 703.15 | 666.96 | 547.91 | -5.15% | -10.34% | 9/9 |
| `json_scan` | 198.52 | 195.33 | 157.59 | -1.60% | -7.46% | 8/9 |
| `bfs` | 1236.65 | 1221.80 | 1014.30 | -1.20% | -4.08% | 8/9 |
| `cfg_dfa` | 528.23 | 524.86 | 445.54 | -0.64% | -0.34% | 7/9 |
| `ecs_soa` | 310.27 | 305.61 | 255.07 | -1.50% | -0.01% | 4/9 |
| `knucleotide` | 951.19 | 957.83 | 960.67 | 0.70% | 1.65% | 1/9 |
| `rel_tree_walk` | 1153.32 | 1165.68 | 1156.12 | 1.07% | -0.64% | 4/9 |
| `hash` | 517.35 | 513.22 | 476.36 | -0.80% | 0.00% | 7/9 |
| `sort` | 1419.48 | 1417.73 | 1386.01 | -0.12% | 0.00% | 8/9 |

The largest remaining gaps in this subset are JSON scanning (23.95%), ChaCha20 (21.73%) and BFS (20.46%).
The extra instructions in `knucleotide` are a regression. The two unchanged controls illustrate the variation in cycles alone.
Building the same source with `032dba41` reproduced the old code.
With `1c5a79d9`, it reproduced the candidate code. Keep the current-edge proof:
the old proof returned wrong values after branch redirection and across a loop back edge.

## Historical planning assumptions

The original Modus plan used 4.5 GHz on all cores and nine effective cores.
It targeted 1,000,000 nonblank, non-comment lines per second in debug and 300,000 in release.
The following estimates describe that plan. They do not predict the current self-build.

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

`formulatool measure --many-files` distributes the same procedure stream as
`build/corpus.fm` across 2,048 files in 32 local modules. Vary sizes from
small helpers to files above the chunk threshold. Keep the order and sizes
deterministic. The root calls into the other modules so discovery, import
resolution and file scheduling contribute to the measurement. Count module
headers and the entry point separately from the shared procedure stream.
Generate the files before timing. Use `--many-files --scaling` to compare
worker counts on the same input.

`formulatool measure --scaling` uses the real compiler sources. It discovers the
default worker count from the compiler, then compares it with one worker and
intermediate powers of two. Five samples give a median that tolerates two
outliers. Each row uses the phases of the median run, not a combination of
unrelated minima. Each process runs alone in the series: concurrent timings
measure contention. These timings are observations, never a test threshold.

- **`lines per second`** of a whole build of a corpus in each mode, and the time of each phase from the message `Complete`. The corpora: a generated corpus of 1,000,000 lines with the mix of declarations of modus; the translated `src` of modus when it exists.
- **The time of each phase on one thread**, so a loss of the parallel split does not hide a slow phase.
- **The parallel speedup**: the time on 1 thread divided by the time on 16 threads.
- **The code**: the measure runs of `modustool screenshots` on the image built by formula in release and on the image built by LLVM, the same day on the same machine.
- **The memory**: the peak of committed memory of a build of modus. Plan value: under 4 GiB.

## The rules

- **Measure, do not guess.** Each figure of this file is a plan value until its phase exists. The first measure of a phase replaces its row, with the date and the corpus.
- **Measure with an optimised build** of the compiler (`build/formula`, built with `--release`). Iterate with `build/formula-debug`.
- **A loss is read to its cause.** A phase that goes past two times its row is a fault of design to read before new work on that phase.

## Where the risk is

- **The release optimisations and the allocator** are 75% of the release budget, and the speed of the code depends on them. If the code is past 1.5 times LLVM, the passes grow; their cost is then measured against the margin of 1.8.
- **The growth of inlining** is the largest unknown of the release row: each phase after it works on the inlined code. Its factor is the first measure of the release mode.
- **The retired C seed** kept each value on the stack. A compiler built by chibicc ran several times slower than the one built by clang. That build served the first bootstrap chain only; its speed was a measure, not a target.

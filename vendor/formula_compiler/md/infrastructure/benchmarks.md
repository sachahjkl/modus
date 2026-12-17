# The benchmarks

## Purpose

Read the processor brand from CPUID and the kernel release from uname. These values
describe a run even when the host does not mount procfs. The brand is for display only.
Use the feature checks of std:simd to select instructions.

The benchmarks find where the optimiser and the backend of formula make code slower than C, Rust and Odin. The goal of the release mode is code at most 1.5 times the time of LLVM ([speed_budget.md](speed_budget.md)); clang, rustc and Odin all use LLVM, so each ratio to C is a distance to that goal. The programs and their rules are in [../../benchmarks/README.md](../../benchmarks/README.md).

## The programs and what each one stresses

Each program stresses one part of the code generator that the others do not, so a ratio points at a part:

| Program | The part that it stresses |
|---|---|
| `sort` | Branches that the processor cannot predict; loads and stores in place |
| `nbody` | Float registers across a loop, square roots and divisions |
| `matmul` | One loop of loads, products and stores |
| `hash` | Products and loads at random places |
| `nqueens` | Recursion: the prologue, the epilogue and the arguments of millions of small calls |
| `trees` | Allocation and recursion: an arena in formula and Odin, `malloc` in C and Rust |
| `fannkuch` | Small integer arrays on the stack: reversals, rotations and copies |
| `spectral` | A call, a conversion of an integer and a float division for each element |
| `mandelbrot` | A short float loop with an early exit |
| `sha256` | Rotations, shifts and additions of 32 bits, with many values live in registers |
| `words` | A loop over bytes with a state, and a string search |
| `knucleotide` | A hash table with string keys: hashes over bytes and comparisons of keys |
| `bfs` | A queue and loads near each other in memory |
| `interp` | A `switch` on the operation of an instruction in a hot loop |
| `lz` | Unaligned loads, byte comparisons and a table of places |
| `regpressure` | 24+ simultaneous live variables across inner loops and function calls: spilling, live-range splitting, and register coalescing |
| `sroa_alias` | Small (`<= 16B`) and large (`> 16B`) value structs, struct returns, slice-of-structs, and aliasing pointer stores: SROA, copy/load forwarding, and alias analysis |
| `cfg_dfa` | Dense `switch` state-machine transitions, multi-exit loops, and bitset dispatch: jump tables, phi lowering, and block layout |
| `bitpack` | Dense bit-packing/unpacking, varint/LEB128 decode, `bswap`, `popcnt`, `clz`, `ctz`, and rotates: bit-twiddling instruction selection and carry chains |
| `simd_scan` | `#simd` and `for #simd` byte scanning and reduction against `clang` auto-vectorization |
| `json_scan` | Zero-copy branchy JSON tokenizer/scanner with escaped strings and integer/float scanning: bounds-check elimination and branch layout |
| `chacha20` | 16-register ARX quarter-round cipher kernel over a multi-megabyte buffer: exact 16-register pressure, 32-bit rotates, loop unrolling, and inlining |
| `ecs_soa` | Structure-of-Arrays entity physics and collision pass with generational handle indirection: induction variables, LICM, and bounds checks |
| `expr_vm` | Tagged `union` bytecode VM with dense `switch` dispatch and value stack: tagged union layout, switch tables, and hot loop regalloc |
| `ray_bvh` | 3D ray-AABB slab intersection and BVH traversal in `f32`/`f64`: branchless FP min/max, if-conversion/cmov, and FP register pressure |
| `graph_dijkstra` | Binary-heap priority queue and CSR adjacency graph shortest path: nested indexing and heap sift-down branches |
| `bigint_mul` | Multi-limb big integer multiplication and carry chains using `u128`: `mul`/`adc` 128-bit codegen |
| `aosoa_particles` | `#aosoa[8]`, `#soa`, `#no_alias` and `#simd[auto]` particles with `@(hot)` and `@(cold)` fields: the use of cache lines and the width of the vectors |
| `bitfield_packet` | `bit_field u64` and big-endian header fields read and written with typed `read` and `write`: shifts, masks, sign extension and `bswap` |
| `rel_tree_walk` | A tree of 16-byte nodes linked by `#rel(i32)` relative pointers: the cache footprint and the code of a relative dereference |
| `slice_simd_saxpy` | Element-wise operators on large `[]f32` and `[]i32` slices whose length is not a multiple of 8: vector throughput and scalar tails |
| `threaded_vm` | A bytecode interpreter with `#threaded switch`, `continue switch`, `#unlikely` and `@(cold)`: indirect branches and threaded dispatch |

## The decisions

- **Whole programs with real algorithms.** A difference of cost then comes from code that a user writes, not from one operation.
- **One algorithm, idiomatic programs.** 15 programs exist in C, Rust, Odin and formula. 17 programs exist in C and formula only: the 12 programs of the adversarial gauntlet and 5 programs of data-oriented constructs. A difference of cost is then a difference of code generation, not of algorithm. A program in a language uses the normal forms of that language, so the bench does not measure formula against C written as formula. Where the normal form of a language is a different allocator (`trees`), the README of the benchmarks says which one each language uses.
- **The folders are the list.** A benchmark is a folder of `benchmarks/` with a `build.fm`; a language is present when the folder has `<name>.c`, `<name>.rs` or `<name>.odin`. A new program needs no change of the tool.
- **The x86-64 baseline in each language.** `clang -O2 -march=x86-64`, `rustc --edition 2021 -C opt-level=3 -C target-cpu=x86-64`, `odin build -o:speed -microarch:x86-64`, and `formula build --release` with the self-hosted `stage3_release`. No language gets AVX or FMA, so the instructions that each compiler can choose are the same, and a float result keeps its bits. Odin takes `-microarch:x86-64` explicitly: its default uses SSSE3 and SSE4.1.
- **One major version of clang, chosen by the owner.** The dev shell `.#bench` holds `llvmPackages_18.clang`, the version that the owner pinned, named by its version so that an update of nixpkgs does not move the C reference. A new version moves the yardstick: on 2026-12-10, clang 21 gave `sha256` 4,719 M user instructions and 1,013 M cycles, clang 18 4,946 M and 1,058 M. A change of version is the decision of the owner, not of a performance round, and it comes with a new published file.
- **The tools come from `PATH`.** The dev shell `.#bench` gives clang, rustc, odin and perf, and each shell gives taskset and setarch. A missing compiler removes its column, and `bench` names it on the standard error: a host with formula only still measures formula. A missing `setarch` or `env`, or under `--cycles` a missing perf or taskset, stops the bench, because no column can be measured without them.
- **The inputs come from the program.** One generator with one seed, in each program: no input file, and the same input in each language.
- **The same result is a condition.** The result is the first line of the standard output. The reference is the result of C, or of the first present language when C is absent. Two results are equal field by field (fields separated by spaces): a field with a `.` in both results is a float, equal when both round to the same 9 significant digits; another field is equal byte for byte. A `.` and not an exponent marks a float, because a hex digest holds `e`. The form of a field decides, so no list of float benchmarks exists to keep. `bench` stops when a language or a later run gives another result: a fast wrong program measures nothing.
- **The least cost of N runs.** The noise of a host only adds cost. The runs of the languages alternate (C, Rust, Odin, formula, then C again), so a change of the load during a benchmark touches each language.
- **A fixed start for each run, and N positions of the stack.** The start of the stack of a process holds its environment, so the size of the environment sets the alignment of each local. On 2026-12-10, `nbody` in C took 993 M to 1,193 M user cycles with environments of the same host that differed by 16 to 32 bytes, and 1,377 M under the environment of `formulatool` in a worktree; the instructions were the same. `nix develop` turns off address randomization, so the path of a worktree alone moved a benchmark between two worktrees. Each run therefore starts as `setarch -R env -i BENCH_STACK_OFFSET=<k bytes> <program>`: no randomization, an empty environment and one variable of 16 × (run index mod 64) bytes. The position of the stack is then a function of the run index only, the same in each worktree and on each host, and the least of N runs is the cost at the best of N positions, for each language alike. With 4 runs or more, the positions cover each alignment of 64 bytes. perf stat counts the program alone: `setarch`, `taskset` and `env` run before it. In wall time, the two wrappers add about 1 ms to each run.
- **User cycles and user instructions on one processor, on demand.** `bench --cycles` counts `cycles:u` and `instructions:u` with `perf stat`, with the process fixed by `taskset` on the last processor that the bench may use (Linux sends more of its own work to processor 0). The other processes of a loaded host add wall time to a run, and the kernel adds its cycles; neither adds user cycles. A process on the other hardware thread of the same core still slows the run, so the least of N runs stays the measure. The count of instructions does not depend on the load at all: between two commits, a change of instructions is a change of code, and a change of cycles with the same instructions is noise or a change of stalls. The wall time stays the default, because `perf` needs a kernel that allows counters to a user (`perf_event_paranoid` at most 2).
- **A results file next to the table.** `bench` writes the Markdown table to `build/bench/results.md` and the results to `build/bench/results.tsv`. The file starts with lines `# key<TAB>value`: the commit (with `-dirty` when a tracked file differs from it), the date, the machine, the kernel, the runs, the processor and the version of each compiler. The tool writes them, so the numbers carry their conditions. Then comes one line for each benchmark: the name, the result, and a column `<language>_<measure>` for each language and measure (`nanoseconds`, or `cycles` and `instructions`), `-` where a language is absent. Every column is always there, so two files from two hosts compare.
- **One source for the published numbers: `benchmarks/results.tsv`.** The published run is the full cycles run that `bench --cycles --publish` writes. `formulatool site` makes the table of the benchmarks page (`{{BENCHMARKS}}`) and the ratio of the home page (`{{BENCHMARK_SUMMARY}}`) from it; the root README shows a generated summary with the measured revision. Partial runs cannot replace the published data. The site stops when a folder of `benchmarks/` has no row or a row has no folder, so a new program cannot go unmeasured on the page. The TSV file is the source, and not a table of a README, for three reasons: the tool writes it, with exact counts and its provenance, so no number is written by hand; `bench --compare` reads it, so the published run is the baseline of the next round; a Markdown table is a rounded view, and reading it back loses the counts.
- **`bench --compare <old> <new>`** reads two results files of the same measure and prints, for each benchmark in both, the formula cost of each, its change, the change of the instructions, and the ratio to C of each file; the last row is the geometric mean. After the table, it names each benchmark that is in one file only, and each benchmark whose result changed (a result `-` is unknown and not compared). A performance round runs `bench` before and after, and compares.
- **Opt-in.** A cost depends on the host and its load, so `bench` is not part of `test` or of `nix flake check`.

## Compiler build times

Sections 1–3 of the benchmarks page show a fixed compiler snapshot. `formulatool site` draws the charts and fills the tables from `benchmarks/compiler-results.tsv`. The 16-thread Formula rows also supply the last points of the scaling chart. The phase chart shows each phase as a share of the sum of the three phase medians. That sum can differ from the median build time. Section 4 uses the runtime results from `benchmarks/results.tsv`.

## Refused forms

- **The table of `benchmarks/README.md` as the source of the site.** It is a rounded view that a person copies; the site would parse Markdown, and `--compare` could not read it.
- **Numbers of the benchmarks written by hand in a page.** A page of notes held the ratios of an older run and the speedups of `--cpu` targets; the home page and the root README held other ranges. Each one drifted from the measure. A page shows the published file, or links to it.
- **A random position of the stack for each run** (address randomization on). A result then moves between two runs of the same commit by as much as the bias, and a comparison of two commits needs many runs. A fixed sequence of positions gives the same numbers for the same code.
- **One fixed environment and one position.** It removes the dependence on the host, but each program keeps the cost of one position, lucky or not, and a change of code that moves a local moves the cost as much as a better code would.
- **A column for `formula run`.** It ran the same release code as the executable, compiled in memory, so its cost was the cost of the formula column plus the compile. The compile has its own measure (`measure`), and under `--cycles` the threads of the compile all ran on the one processor. The column measured nothing that the others do not.
- **JSON for the results.** The rows are flat: one benchmark, a few numbers. A TSV reads with a split by tabs, a person reads it in a terminal, and it has the form of the first baseline of the performance round.
- **Micro-benchmarks of single operations** (one addition in a loop). The optimisers of LLVM remove or vectorise such a loop, and the measure then says nothing about real code. A small program that shows one cause of a ratio is a reproduction, written next to the fault, not a benchmark.
- **The sorts and hash tables of the standard libraries.** They compare libraries, and formula has none. The program writes the algorithm.
- **A time measured inside the program.** Each language needs its own clock; the cost of the process is the same measure for each language.
- **Hardware counters as the default.** A host where the kernel refuses them would have no bench.

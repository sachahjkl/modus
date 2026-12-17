# Large procedures

Status: **planned and built on 2026-12-11, in the night mode of the owner.**

## Purpose

A procedure of 100,000 blocks checks, but its build stops or takes minutes. A generated program, a parser written by hand or a table as code reaches that size: the build must take time and memory in proportion to the procedure, not to its square.

Measured on 2026-12-11 (`stage3_release`, `--threads 1`, a machine under a load of 60), with `work :: proc(x: int) -> int` whose `x` comes from a global:

| Shape | Debug | Release |
|---|---|---|
| 10,000 `x == i ||` in one condition | 1.1 s | 0.8 s |
| 30,000 `||` | 6.4 s | 5.4 s |
| 10,000 `else if x == i` | 1.4 s, 195 MB | 95 s |
| 30,000 `else if` | 4.0 s, 803 MB | more than 120 s |
| 10,000 runs of `if x == i { y += i }` | 2.1 s, 285 MB | 1.3 s |
| 30,000 runs of `if` | 1.9 s, 1.7 GB | 1.9 s |

## The four costs and their algorithms

1. **The threading of jump-only blocks** (`opt_cfg_cleanup`, step 3). For each jump-only block with phis, the pass walked each instruction of the procedure to check that only the phis of its target read its phis. A chain of `else if` has one such block for each level: 5,000 of them took 90% of a release build of 25 s (`perf`, `opt_cfg_cleanup` and `ir_value_operands`). The fix counts once the uses of each phi in the procedure, and keeps the counts exact as the step threads a block: it subtracts the uses of the phis of the block, which become `Nop`, and of the slot of the block in the phis of its target, and adds the uses of the new slots. The check of a block then counts the uses in the block and in the phis of its target alone. The decisions are those of the walk, so each output keeps its bytes.
2. **The tests of dominance of the value numbering** (`opt_values_number`) walk the chain of dominators, as deep as the chain of `else if`. The numbers of a walk of the dominator tree, its entry and its exit, answer each test in two comparisons (`ir_cfg_dominance_numbers`, `ir_dominance_numbers_dominate`). The value numbering computes them once, in its own arena; `ir_cfg_dominates` keeps its walk.
   - Refused: the numbers in each `Ir_Cfg`, for each caller of `ir_cfg_dominates`. Written by `ir_cfg_compute`, they cost 0.12% of a debug build of `src/driver`; written at the first long walk, the larger test cost 0.11% to 0.16% more, even when no test took the numbers, as the inliner keeps a smaller callee. The profile of a release build of 10,000 `else if` named the value numbering alone (94.5% after step 1).
3. **The dominators** (`ir_cfg_compute`, Cooper, Harvey and Kennedy) cost n * n on a block with n predecessors, the join of a condition of n `||`. Each test of the condition dominates the next one, and the predecessors of the join come in the order of the tests: each intersection walked from a test up the chain to the first one. The intersection takes the predecessors from the last one: each walks one step, and the tree is the same, as it does not depend on the order. In release, `opt_cfg_cleanup` then removed each of the n dead blocks of the condition from the list of the join one at a time, each removal a move of the list (`opt_remove_pred_at`): one pass over each list drops them all, in the same order (`opt_remove_dead_preds`).
   - Several dead blocks can share a reachable successor. Mark that successor after filtering its predecessor list and phi columns, so each list is filtered only once. The mark still means reachable during the later CFG passes.
   - Refused for now: Lengauer and Tarjan, or the semi-dominators with the nearest common ancestor. They bound each shape, but cost more than two rounds of the intersection on the small procedures that make most of a build; the order of the predecessors makes each measured shape linear. They stay the way for a shape that this order does not cover.
4. **The liveness of the allocation of debug** holds a set of each block over each value: 30,000 runs of `if` take 1.7 GB, 100,000 more than the system gives. The sets serve only to extend the interval of each value that lives across blocks: its start to the start of each block where it lives in, its end to the end of each block where it lives out. From each use, a walk up the predecessors to the block of the definition marks those blocks once for each value (`ra_sparse_liveness`): its work and its memory are the size of the liveness. The allocator keeps the sets while the four of them take at most 64 MB (`RA_DENSE_LIVENESS_BYTES`), as they are faster on a procedure of the usual size, and walks past it. Both give the same intervals: a compiler that always walked gave the same bytes for `src/driver` in 8 forms, the 66 builds of `benchmarks/` and the shapes above, and passed the suite.

Each step is one landing with its test, the time of each shape above, the bytes of each output, and the cost of a build of `src/driver`. The test of each step is a generated procedure of the shape that the step makes linear, built in a bound of time (`tests/stress/large_procedures.fm`, opt-in, as its result depends on the load of the machine). Steps 1 and 2 land together: the chain of `else if` needs both, as the value numbering takes the time that step 1 frees.

## Done

- **Step 4, on 2026-12-11.** 30,000 runs of `if` build in debug with 105 MB instead of 1.7 GB, 100,000 runs in 6.4 s with 292 MB instead of no build, and 30,000 levels of `else if` with 115 MB instead of 803 MB. Each output keeps its bytes. The cost of a `--threads 1` build of `src/driver`: debug +0.001%, release +0.000%, `check` 0.000%.
- **Step 3, on 2026-12-11.** A condition of `||`: 30,000 terms 6.4 s to 0.12 s in debug and 5.4 s to 0.28 s in release; 100,000 terms 0.39 s and 1.9 s. Each output keeps its bytes. The cost of a `--threads 1` build of `src/driver`: debug −0.010%, release −0.086%, `check` 0.000%.
- **Steps 1 and 2, on 2026-12-11.** A release build of a chain of `else if`: 5,000 levels 25 s to 0.4 s, 10,000 levels 95 s to 0.05 s, 30,000 levels more than 120 s to 0.15 s (under a load of 60 to 110). Each output keeps its bytes: `src/driver` in 8 forms, the 66 builds of `benchmarks/`, and the shapes above. The cost of a `--threads 1` build of `src/driver`: debug +0.002%, release −6.18%, `check` +0.002%: the compiler has such chains, and step 1 alone gives −6.2%.

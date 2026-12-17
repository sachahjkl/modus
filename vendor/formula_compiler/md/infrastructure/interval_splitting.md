# Splitting the interval of an evicted value

Status: **designed on 2026-12-11, in the night mode of the owner; step 1 measured and step 2 built the same day. Step 3, one rule of eviction, is refused by the measure of step 1. On the same day the split moved into the scan by density ("The split inside the scan"): the first form allocated each split procedure again, which cost 0.59% of a release build of `src/driver`, and the owner asked for less than 0.1%.** The entry of `ROADMAP.md` named the problem: a value has one location for its whole life, so the allocator evicts a value used everywhere for a short value of a loop, and release scans twice to keep the better of two rules of eviction ([compiler_architecture.md](compiler_architecture.md), "In release, the scan runs a second time").

## The constraint that decides the design

The selection of amd64 reads one location for each value: `alloc.value_reg[v]` or `alloc.value_slot[v]`, about 100 times in `src/backend/amd64/select.fm`, and so do the verifier (`backend.allocation_verify`) and the printer of `formula ir`. The splitting of Wimmer and Franz (2010) gives each part of an interval its own location, so each of these readers asks for the location of a value at an instruction, and the selection writes the moves between the parts and on each edge where the locations differ. That changes each reader at once.

## Decision: split the value in the IR, not the interval

The split is a new value in the IR, so each value keeps one location and no reader changes: a `Store` of the value to a slot of its own at the end of the preheader of the loop, and a `Load` of a new value that the uses after the loop take. Inside the loop the value is in memory; outside it, in its register.

Refused: the parts of an interval in the allocator (Wimmer and Franz), which changes each reader of a location; a split before the first scan, from an estimate of the pressure of each loop, which splits values that the scan would have kept in registers.

## The measure of step 1 (2026-12-11)

A build of the allocator that prints each eviction of the scan by density, over a release build of `src/driver` and of `benchmarks/`:

- `src/driver`: 1,773 procedures evict. The scan evicts a value heavier than the new one 3,577 times, in 1,070 procedures: these are the cases where the two rules differ. Only 194 of them (5%) happen in a loop that the evicted value passes through; in `check_stmt`, 2 of 54.
- The scan evicts a value that passes through the loop of the eviction 4,509 times, in 1,031 procedures: 138 M of the 596 M of spilled weight (23%). In `nqueens:main`, 811 M of 1,944 M. Such a value goes to the frame for its whole life, where a split costs a store before the loop and a load after it.

So a split around a loop does not remove the shape of `check_stmt`, and step 3 is not reachable this way: release keeps its two scans. The split targets the second kind of eviction.

## The split inside the scan (`src/backend/register_allocate.fm`)

Only a tracked loop at depth two or more can trigger a split. Compute that mask before sizing the scan arrays.
An empty mask needs neither spare intervals nor split state. The whole-weight scan remains independent of splitting.

1. **The scan by density splits the value that it evicts** (`ra_split_try`), when the value passes through a nested loop around the place of the eviction and is an `Integer_64`, a `Float_64` or a `Float_32`. Release only: a debug build keeps one scan and no split.
2. **The loop is the outermost of these that fits.** It has one predecessor outside it, which ends with a jump, and one exit block whose predecessors are all in the loop (`ra_split_loop_shape`, found once for each loop from its set of members). The definition dominates the preheader and is outside the loop, and each loop around the preheader holds the definition: a loop that does not keeps the value live at the header, as the store reads it at each round. No use is in the loop, the exit dominates one use, and after the rewrite the value is live neither at the header nor at the eviction: a walk back from each use that keeps the value, and from the store, stops at the definition. The accesses that the eviction sends to the frame, the definition and each use at its place, weigh more than twice the store and the load.
3. **The load goes in the nearest block that dominates each use that takes it**, before the first of these uses there, and no deeper in loops than the exit. Only the preheader writes the slot, and every path to such a use passes the preheader after the definition, so any place that the exit dominates reads the current value.
4. **The intervals change in place.** The store and the load take odd positions, which no instruction holds: the store just before the jump of the preheader, the load just before its first use. The value ends at the store, or at a use that keeps it; it keeps its register up to there, and the register goes to the interval that the scan evicted for. The load gets an interval from its walk back to its block, with its weight, its loops and the registers that the calls in it destroy, and waits in `sorted` after the place of the scan. Its slot takes a place of its own after the stack slots. The arrays of the values keep room for the 64 splits of a procedure.
5. **When the scan split, it scans again by density from the start** (pass 1 of `register_allocate`), with no split. The splits of one scan come one eviction at a time: the scan evicted for good the values of the loop that it met before a split freed a register, as the counters of the outer loop of `bigint_mul`. With the intervals of the splits from the start, the second scan keeps them in registers, as the second allocation of the first form did.
6. **The uses come from one walk of the instructions**, at the first split that reaches it: a procedure whose candidates fail the tests that need no use walks nothing. The walk tests each operand in line, and calls the procedure that records a use only for a candidate.

A load that the second scan leaves without a register copies the slot to a place of the frame: 3 of the 44 splits of `src/driver` (`write_zsh`, `resolve_anon_struct`, `write_decl_interfaces_json`), none in `benchmarks/`. The first form undid such a split with a third allocation; the scan keeps it, as the value keeps its register before the loop.

## Refused on the way, with their measures

The first form, landed in f4d23d3e:

- **A second allocation of each split procedure**, after a split of the values that the first scan evicted: +0.59% of a release build of `src/driver` against no split. The second allocation and its graph, liveness, intervals and slots took 0.48 points; reusing the graph would have saved 0.06.
- **The load at the start of the exit.** In `regpressure` the exit block holds 24 phis and the only use is two blocks later, so the second scan sent the load to the frame: +1.30% instructions.
- **`split_call_free_loop_exits` in the second allocation.** It split the edge block that it made in the first one, a second layer of 24 one-predecessor phis on the exit of `regpressure`: 24 more moves in each outer round.
- **The weight of the interval in the test of weight.** It counts an argument of a phi at the depth of the phi, so the argument that the preheader gives the header of an inner loop counted as a use in that loop: `regpressure` split a value of three accesses for 1.5 M rounds, +0.18% instructions.
- **A threshold on the share of the spilled weight that the splits save, or on the ratio of the weights.** No static measure separated the programs that gain from the ones that lose: `bigint_mul` gains 12% at a share of 0.085, `rel_tree_walk` and `sort` lost at 0.72 and 0.85.

The forms inside the scan, each measured against no split on the same tree:

- **The splits of the first scan alone**, with no second scan: +0.105%, and `bigint_mul` 0.00%: the values that the inner loop evicted before a split stay in the frame.
- **A split before each eviction**: the least dense value of the loop that splits, before the eviction that the scan chose. +0.163%, `bigint_mul` −5.43% and `knucleotide` +1.49%.
- **Splits around an outermost loop.** They save a few accesses for each call of the procedure, where around a nested loop they save them in each outer round. +0.249% (+1.59% in the first form), `sha256` −1.78% and `aosoa_particles` −0.13%, but `bitpack` +0.57% and `rel_tree_walk` +0.23%.
- **A test of the liveness into the exit before the walk** (the dense sets of the dataflow): it ruled out few candidates, and cost 0.6 M instructions more than it saved.

## Measures (2026-12-11)

On the tree of 02cd8c7e, each compiler built by the compiler of master, against the same source with no split:

- **The cost of a build of `src/driver`** (instructions, `--threads 1`): release +0.081%, debug −0.016%, `check` 0. On the tree of 7c5a5086 the parts were: the preparation and the test at each eviction 1.5 M instructions (0.007%), the tests that need no use 4.0 M (0.019%), the walk of the uses 15.0 M (0.071%), the walks of the liveness and the rewrite 6.4 M (0.030%), the second scan 0.2 M (0.001%). The test of the loops around the preheader then took the walks from 118 procedures to 95 and the candidates from 302 to 220, and the walk in line and the shape from the members saved 5 M. 27 procedures split, 44 values in all. The compiler with the split runs its own builds in the same instructions: its loops do not have this shape.
- **Bytes**: each debug output of `src/driver` keeps its bytes; the release outputs change, the Windows executable −1,024 bytes, the ELF object −1,120 and the COFF object −1,040. 3 of the 66 builds of `benchmarks/` change: `bigint_mul`, `json_scan` and `knucleotide`.
- **Instructions**: `bigint_mul` −12.14%, `json_scan` −0.03%, `knucleotide` 0.00%. `chacha20`, `threaded_vm` and `regpressure`, the loops under pressure, keep their bytes: their evictions are of values used in the loop, the case that the scan by density decides.
- **`bench --cycles`** (7 runs, the least): `bigint_mul` −5.7%, from 1.14 to 1.08 times C; `chacha20`, `threaded_vm` and `regpressure` 0.0%, +0.2% and +0.4% with the same bytes.
- **Tests**: `tests/register_split_loop.fm`, in both modes against `#run`: a value of an outer loop split around an inner loop, and a quicksort whose `high` crosses its inner loops and a call. A build that runs the verifier of the allocation after each procedure of amd64 checks `src/driver` in both modes, each file of `tests/` and each program of `benchmarks/` with no fault; `arm64_reach` checks each allocation of arm64 (914 builds), and 400 cases of `formulatool fuzz` give no finding.

## What remains

- **One rule of eviction** needs a split at another place: 95% of the evictions where the two rules differ are of values that the loop of the eviction reads.

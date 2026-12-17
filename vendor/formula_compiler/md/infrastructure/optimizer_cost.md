# Optimizer cost model

## Decision

Byte swaps destroy their input on amd64. Prefer its register when the input dies at the swap.
The usual interval and clobber checks still decide whether the register is available.

Only `bitfield_packet` changed in the 32-program suite against 0f21d806.
Compare release on CPU 15 with 16-byte stack steps. Compare builds on CPU 6 without cache,
one thread, ten rounds rotating all five compilers. Build cycle counts vary under load.
Bytes are the sum of text symbol sizes. The reference has 5,938 bytes.

| Variant | Run pairs | Cycles | Instructions | Bytes | Build cycles | Build instructions |
|---|---:|---:|---:|---:|---:|---:|
| Read low bits from the original word | 15 | +0.20% | +4.26% | 5,963 | +1.74% | +0.073% |
| Delay swapped loads by at least 24 operations | 15 | +1.08% | +2.56% | 5,948 | +0.13% | +0.204% |
| Delay swapped loads by at least 48 operations | 15 | +1.54% | +1.70% | 5,948 | +0.29% | +0.109% |
| Prefer the input register | 21 | −2.30% | −2.61% | 5,929 | +1.38% | +0.0002% |

Keep only the register hint. It removes three copies and wins 17 of 21 cycle pairs.
Another 23 pairs gave −0.74% cycles and 17 wins, with 5.50% more cycles than Clang 18 at -O2.

Use a separate phi limit for rotating a counted loop. Rotation moves the exit to
the latch and makes the exit use the incoming values of the next iteration.
This shortens the header phi intervals so that the allocator can share homes.
Rotation does not copy the loop body. Keep the lower phi limit for unrolling.
Pass only that prefix of the phi tables to the existing clone procedure, so
callers with smaller tables can use the same signature.

Try rotation in a smaller body when the trip count is too high for full
unrolling and the phi count is too high for partial unrolling.

### Loop pressure measurements at 61d0d2d8

Run on CPU 4 of the Xeon E-2388G, at baseline amd64. Disable ASLR and alternate
the order over stack positions spaced by 16 bytes. Report median paired changes
in user cycles and user instructions. The sizes are the ELF symbol sizes of the
two kernels. The executable sizes stay at 21,816 and 22,144 bytes, respectively.

| Program and change | Positions | Cycles | Instructions | Kernel bytes | Cycle wins |
|---|---:|---:|---:|---:|---:|
| `regpressure`, wider rotation | 13 | −4.95% | −22.39% | 4,151 → 3,797 | 12 |
| `regpressure`, rotation series repeated | 21 | −5.59% | −22.39% | 4,151 → 3,797 | 21 |
| `sha256`, smaller-body rotation | 21 | −0.54% | −0.28% | 1,263 → 1,227 | 15 |

Wider rotation alone leaves the SHA-256 binary unchanged. Both programs keep
their reference outputs. In seven no-cache builds of the compiler sources,
with two threads pinned to CPU 4, rotation changed paired build cycles by +0.32%
and instructions by −0.006%. The compilers in this series were built with
the reference compiler.

The `nqueens` and `sort` executables are byte-identical with and without
rotation, both at `61d0d2d8` and at integration revision `0f21d806`.

Pairing adjacent loaded terms within an addition chain kept the SHA-256 kernel
size and instruction count. Its median paired cycle change was −0.57%, with nine
wins in 13 positions. It added 0.53% build cycles and 0.096% build instructions
over wider rotation in five no-cache builds. Keep the original addition order.
Folding adjacent word loads into additions after smaller-body rotation saved
3.52% of SHA-256 instructions and 22 kernel bytes. It added 3.85% cycles over 13
positions and 0.062% build instructions over five no-cache pairs, with −0.03%
build cycles. Keep the separate loads.

Allowing the spill-slot pairing to see the latch in another block alone did not
change either executable. The header phi still serves the exit edge. Giving
more weight to the register of an established cyclic partner after rotation did
not change either executable either.

The discarded context-register prototype reduced `regpressure` cycles by
another 0.52% and instructions by 1.90%, with 18 wins in 21 positions. The kernel
shrank from 3,797 to 3,773 bytes, and the SHA-256 binary did not change.
Together with rotation, it reduced `regpressure` cycles by 6.15% and instructions
by 23.86% against the reference. For SHA-256 the combined changes were −0.52%
cycles and −0.28% instructions. The prototype added 0.14% build cycles and
0.031% build instructions over rotation alone. In seven separate pairs, the
self-hosted prototype used 0.74% fewer build instructions and 0.33% more build
cycles than the reference. Its compiler image shrank from 9,396,192 to 9,383,904 bytes.

Pack four parallel unsigned word recurrences when their pure expressions are isomorphic.
Group equal back-edge shapes, then match ordered operands down to the loop phis.
A shape hash only finds candidates. Exact matching checks operations, rotate counts, and each lane's SSA value.
Each value belongs to one pack. When a later pack needs those values in a new order, permute the existing pack.
Apply the same rule to the back-edge inputs so their lanes reach the correct header phis.
Choose each pack's physical lane order across its uses. A lane-wise operation can share a permutation across its operands.
Change an order only when the change removes more shuffles from its edges than it adds.

Start with a single-block body, a dedicated entry edge and an exclusive exit.
The branch can precede the body or follow it. Extract the header state when the loop can skip its body.
Keep the branch, induction and effects in their original order. Reject scalar consumers inside the loop.
Pack the initial values on entry and extract only the live scalar results on exit.
Reuse loop-invariant motion to move entry packs out of an enclosing loop when their inputs permit it.
Place an extraction at its first use when all its uses are in the exit block.
Bound expression depth, region size and pack count. Require native register operations and keep the scalar form with `--no-simd`.
On baseline amd64, rotate each lane with complementary logical shifts and an OR.

On the Xeon E-2388G, compare against `61d0d2d8` on CPU 0 with baseline amd64.
Disable ASLR, alternate run order and move the stack by 16 bytes across 21 positions.
The ChaCha20 checksums match. The paired median drops by 6.49% in user cycles and 44.87% in user instructions.
The candidate wins all cycle pairs. The measured procedure shrinks from 1,128 to 1,047 bytes.
The executable stays at 17,872 bytes.

Seven two-thread release build pairs use the same inputs and `--cache never`.
The ChaCha20 build uses 0.10% fewer user cycles and 2.03% fewer user instructions.
The driver build uses 0.02% more user cycles and 0.03% more user instructions.
The median driver build takes 1.405 seconds for both compilers.

Treat multiway joins that carry several values as dispatch points for allocation.
The branch arms have mutually exclusive lifetimes even when linear intervals overlap.
Require at least three predecessors and three leading phis. Including two-way joins increased
cycles in `regpressure` by 24.99% across nine paired positions.

On 11 stack positions, `words` and `bitpack` won all pairs against c5943db3.
Cycles fell by 6.33% and 4.41%, and instructions by 20.93% and 7.89%.
The `words` main procedure shrank from 2,292 to 2,151 bytes. In `bitpack`, the main procedure
and round trip together shrank by 149 bytes. The other 30 executables did not change.
Five single-thread self-build pairs used 0.44% more instructions. Median cycles changed from
9.041 to 8.528 billion under varying load. The compiler image shrank by 16,384 bytes.

When two arms load from different fields and apply identical operations, select the offset before the load.
Check that all incoming values of the join agree under the same instruction mapping.
Preserve the single read and refuse volatile memory. Do not speculate either address dereference.

On 13 stack positions, `rel_tree_walk` used 24.04% fewer cycles and 5.54% more instructions.
The median paired ratio to Clang 18 -O2 was 0.82812. The query procedure shrank from 175 to 150 bytes.
No other benchmark binary changed. Three release self-build pairs added 0.07% instructions.
Median cycles changed from 5.858 to 5.828 billion. Both files occupied 9,350,520 bytes.

Visit DCE roots and their preceding definitions in the reverse instruction walk.
Queue a definition only if a live operand reaches it after the walk passed it.
Drain that queue before removing instructions so a back edge can keep its definitions live.
Resolve replacements when marking live operands. Keep the final sweep in the original order.
Keep the common non-replacement operand read in the caller, with the chain walk out of line.
Read alias facts for load forwarding only if a scalar load remains. Share them with the loop passes in the same epoch.
Seed CFG cleanup from the dominator walk when phase C kept its edges.
If folding removed an edge, compute reachability again before deleting blocks and phi inputs.

When the high result reuses a low input register, consume both low inputs first.
Use the flag-preserving materializer between ADD and ADC, including for a zero high input.
If the low sum supplies the high input, read it only after ADD.
Otherwise the old register contents become the high half when both halves share a sum.

On 13 paired stack positions, this reduced cycles by 15.71% and instructions by 11.02% for
`bigint_mul`. The multiply procedure shrank from 542 to 531 bytes. All 13 runs beat Clang 18
at -O2 (median ratio 0.92758). The other 31 executables did not change.
Five single-thread self-build pairs used 10.58592 versus 10.58585 billion instructions.
Median cycles were 5.979 versus 6.006 billion. Both outputs occupied 9,350,392 bytes.

A2007 reserves symbol zero as a permanent noncandidate. Map out-of-range encodings to this entry
before the candidate lookup. The hot scan then branches only on a candidate hit.

Start with an opt-in `formula ir <file> <procedure> --release --cost` report on actual compiler IR.
Keep cost walks and allocations out of normal builds. Report the stage, scope, units, limits and reason for each decision.
A score never establishes legality. An SSA dependence chain is not a machine schedule.
Never label an uncalibrated estimate as measured cycles.

Two experiments explain this order. A byte branch removed 3.40% of BFS instructions.
Reusing a dead rotation input removed 4.06% of ChaCha20 instructions.
Median cycles rose by 0.83% and 0.53% across 13 stack positions. Neither change survived.
Sharing a JSON delimiter mask caused a spill. See the [measurements](speed_budget.md#rejected-instruction-selection-at-7e79a805).

## First observation

Read the final release SSA before register allocation. Use the same lowering and optimization as the dump.
Count explicit operations and follow the longest local operand path. Parameters, phis and external values are inputs.
Trace a natural back edge from its phi argument to the same header phi. Stop at other header phis.
This tests structural dependence only. It cannot prove that a path executes or that two addresses are independent.

Propagate each use backwards to its definition. A phi uses each argument on its own incoming edge.
Use the allocator's home predicate and register classes. Count the union at exits and scan instruction boundaries backwards.
Compare two adjacent, independent, nontrapping integer operations in either order. The outer live sets are identical.
Only the middle set changes. Prefer a swap only if it lowers the integer peak of the entire block.
Count the exit once and each boundary before a non-Nop instruction once. Track the maximum, its multiplicity
and the next smaller count in one backward scan. Only the pair at a unique maximum can improve the peak.
Keep that candidate separately from the smallest swapped middle count. The latter gives a representative
comparison when no exchange wins. Report both block peaks and keep the original order on a tie.
This avoids a target timing assumption. Never apply the exchange. Decline a comparison without a legal pair.
Bound the input tables and charge graph visits to a shared budget. Discard incomplete results.
Assembly and expansion declarations lack standalone SSA. Report that boundary and continue with the other procedures.
An actual lowering failure still fails the command. Do not mask it as a missing cost estimate.

## One level of self-inlining

Run tail recursion elimination first. A back edge costs less than a copy of the body.
After that pass, test one level of self-inlining for small procedures with direct recursive calls.
Copy the current SSA once and use it for all eligible call sites in the original body.
Calls inside the copy still reach the original procedure. Never expand them again.
Use the ordinary eligibility and non-leaf size limits. Limit the body to two recursive sites and two scalar parameters.
This keeps observable effects in order. The parameter limit bounds the extra values that a recursive copy can keep live.
The limit is a conservative filter. It does not predict spills.

The four-parameter search in `nqueens` gained no speed from full or partial self-inlining.
Its main procedure already contains nested copies from ordinary inlining and accounts for all sampled cycles.
Refusing ordinary inlining of self-recursive callees reduced code size but slowed this search.
In `sort`, partition and insertion account for about 95% of sampled cycles. The frame and recursive call sites account for about 2%.

Against `bec7caf3`, `trees` used 20.8% fewer user instructions and 28.2% fewer paired median user cycles on CPU 6.
It won at all 21 stack positions, spaced by 16 bytes with ASLR off. Other jobs shared the machine during timing.
The two expanded procedures grew from 232 to 491 bytes in total. The `nqueens` and `sort` binaries were unchanged.

## Five connected analyses

1. **Transformation cost.** Compare the existing form and a legal alternative on the same region.
   Keep work, dependence depth, memory traffic, branch risk and code size separate.
   Keep the current form if a decision depends on an unsupported operation or unknown target cost.
   Do not add independent latency and throughput estimates as if they ran in sequence.
2. **Register pressure.** Track simultaneous live values by register class. Account for live-ins, live-outs and phi edge uses.
   Compare estimates with actual reloads and spills. Live counts are not spill counts.
   Consider shortening a live range, splitting it or recomputing a cheap value before evicting another.
3. **Loops.** Separate loop-carried dependencies from independent operations in one iteration.
   Compare scalar, unrolled and vector forms with their guards, tails, code size and pressure.
   Preserve trap order and writes before a failing iteration. Never infer a trip count from one trace.
4. **Checker evidence.** Reuse bounds, disjoint storage, lifetime and call-site facts only while their operands and scope remain valid.
   Distinguish a missing proof from a proven violation. Effects alone do not prove purity or disjoint storage.
   A profile can rank a legal specialization. It cannot replace a required guard.
5. **Machine dependencies.** After selection, account for true dependencies, flags, address generation, implicit operands and register constraints.
   Distinguish instruction latency, reciprocal throughput, micro-operations, execution ports, fusion and encoded bytes.
   Calibrate scheduling separately from the ISA allowed by `--cpu`. Tuning must never authorize a new instruction.

## Periodic memory loops

Treat a periodic guard as a partition of the induction domain. Require a fixed,
aligned interval with an exact number of periods. Keep the original iteration
for the active phase. Clone only the path that skips the guarded arm for the
other phases. Preserve the order of memory operations and calls. Update the
header phis after the full group. Separate sweeps would change what later loads
observe when an indirect store in the guarded arm writes a later element.
Bound both the number of copies and the work of checking uses.

Reject body phis and any latch input that would refer to a phi omitted from
the copy. Check that each copied definition appears once and precedes its
copied uses. Compute all next phi inputs from the same previous state so that
two phis can exchange values. Leave volatile accesses in the original loop
if they would need to be copied. An access in the active arm stays in place.

### Disjoint address proofs

Represent each ordinary memory access by its base, byte width and index
expression, with the control edge that establishes its bounds. Compare only
pairs that a proposed schedule reorders. A proof for different columns gives
no proof for two indices into the same column.

In the entity loop, iteration zero can update a position that iteration one
then reads through its target handle. This dependence exists even if every
column occupies a separate allocation. A safe batch can stage targets and
generation tests only if the writes cannot change those inputs. Before reading
positions in a batch, also prove that no valid target in the batch can name an
earlier element of that batch. A self-target or a target from a finished batch
does not create that dependence. Leave uncertain batches in source order.

If a transformation needs a runtime proof, bound each relevant byte range
without wrapping. On the success edge, record which pairs the range checks
prove disjoint. On the failure edge, run the scalar loop with its original
guards. The range checks do not authorize a new dereference. The experiment
does not add this versioning path.

### Measurements at 61d0d2d8

Compare baseline amd64 release executables on CPU 2. Disable ASLR and alternate
the order over 21 stack positions, spaced by 16 bytes. Check each checksum.
The changes are paired medians. Code size is the ELF symbol size.

| Program | User cycles | User instructions | Hot procedure bytes | Cycle wins |
|---|---:|---:|---:|---:|
| `sroa_alias` | −11.34% | −13.33% | `main`: 1,941 → 3,173 | 21/21 |
| `ecs_soa` | +0.16% | 0.00% | `step_physics`: 833 → 833 | 7/21 |

The entity executable matches the reference byte for byte. The periodic group
changes the record loop and keeps the ordinary unroll pass for other loops.
Seven paired release self-builds on the same sources, with two threads pinned
to CPU 2 and no cache, use 0.005% fewer user cycles and 0.045% more user
instructions. The cycle pairs split four to three. Both compilers produce the
same image, also with one thread.

## Branches and profiles

Keep edge frequency separate from predictability. Alternating and random outcomes can have the same frequency.
Consider fall-through layout, moving cold paths and conditional moves. Include the work of computing both arms.
Never speculate a trap, a volatile access or an effect. Evaluate cache locality and indirect targets on real inputs.
A future optional profile needs stable identities and a source fingerprint. Reject stale records.
Keep profiling and expensive schedule exploration out of the default release budget.

When a guarded comparison reads two indexed cells and chooses one index, carry the chosen value as well.
Match both reads to the first read at the join. Keep their order and the original guard.
On the edge that skips the comparison, execute the original read after the guard.
Convert the index choice to a select only when its two paths contain no work.
Do not use a volatile or atomic read. Limit the rewrite to one index phi and one scalar read.
Check the entire join for additional phis. Keep the guard distinct from the join.
Check dominance after resolving replacements. Require each same-block definition to precede its new use.
Keep the original form when a memory operation or another effect separates the compared reads from the branch.
On amd64, let two adjacent integer selects share the flags of their sole comparison.
Each select must preserve flags while preparing its operands and moving its result.
When both reads use one base and one scaled index with distinct constant offsets, share the scale operation.
Encode each offset in its memory displacement. Use only full-width wrapping address arithmetic.

When a join selects between an unchanged value and one wrapping addition, inspect the condition's incoming edges.
If each edge supplies a constant condition and only one edge needs the add, compute it on that edge.
Translate operands from local phis to their incoming values. Keep other join work in place.
Require direct jumps to the join and a single use of the add. This avoids copying work or adding blocks.

### Dispatch copies at 61d0d2d8

On CPU 3 of the Xeon E-2388G, dispatch copies reduced median paired user cycles in
`interp` by 10.13% and user instructions by 5.99%. The candidate won all 13 pairs.
Alternate the order and move the stack by 16 bytes with ASLR off.
The main procedure grew from 1,964 to 2,792 bytes. The executable size did not change.
Five paired driver builds with two threads and no cache used 0.03% more user instructions
and 0.15% more user cycles.

### Measurements at f96d2fb0

Compare with the release compiler at `f96d2fb0` on CPU 3 of the Xeon E-2388G. Use baseline amd64 and two compiler threads.
Disable the compiler cache and ASLR. Alternate the order and move the stack by 16 bytes.
Each row reports changes from the same reference. The experiments are cumulative except for the rejected value numbering sweep.
The entries give paired median changes in user cycles, user instructions and no-cache build cycles.
The code sizes are the bytes of `dijkstra` and `main` in the two programs, excluding section padding.

| Candidate | Positions | `graph_dijkstra`: cycles / instructions / build cycles | Bytes | `hash`: cycles / instructions / build cycles | Bytes |
|---|---:|---:|---:|---:|---:|
| Reference | — | — | 1,270 | — | 788 |
| Affine pair before the latch | 13 | +0.76% / 0.00% / +0.36% | 1,270 | −0.67% / 0.00% / −0.13% | 788 |
| Second value numbering sweep | 13 | +0.43% / 0.00% / −0.27% | 1,270 | −0.14% / 0.00% / +0.32% | 788 |
| Carry the chosen load | 13 | +13.31% / +14.47% / +0.36% | 1,302 | −0.37% / 0.00% / +0.54% | 788 |
| Share the comparison flags | 13 | −11.70% / −3.25% / +0.98% | 1,213 | −0.10% / 0.00% / +1.20% | 788 |
| Move the additions to the edges | 13 | −9.05% / −3.25% / −0.34% | 1,213 | −4.95% / −13.38% / +1.04% | 762 |
| Share the scaled address | 21 | −20.60% / −14.22% / +0.61% | 1,197 | −4.94% / −13.38% / +0.20% | 762 |

The final candidate wins 21 and 16 of the 21 cycle pairs, respectively. All outputs match the reference.
The final no-cache program builds use 0.38% and 0.75% more user instructions.
On the compiler sources, seven no-cache release build pairs use 0.24% fewer user instructions and 0.33% fewer paired user cycles.
Four pairs favor the candidate in cycles. This series does not establish a compilation speed change.

Carrying the load alone produced two Boolean tests and additional register moves.
Sharing the flags removed both tests. Sharing the address then replaced two scaled address calculations with one.
The second value numbering sweep changed neither benchmark relative to the affine candidate.
The affine pair shortened the arithmetic dependency but did not show a clear cycle gain in isolation.

### Work between indirect jumps

A jump table can target a phi copy block instead of the case body. A reload in that block
delays the first address calculation of the case. In a dispatch loop, spilling a loop phi
also adds traffic to each back edge and each use of the phi. Count both costs separately.

Compare allocation based on the full live interval with allocation that uses exact
interference inside each block. Prefer a shared register for a phi and its incoming values
when their live ranges do not meet. Account for register clobbers and parallel phi copies.
Any additional allocation work must have a fixed bound.

An uncolored value needs a stack home. It does not invalidate the other register assignments.
Keep a spill-free coloring immediately. If coloring spills, compare its weighted spill cost
with linear scan on the same intervals. Keep linear scan if it has split an interval, since the
coloring describes the original graph. On a tie, keep linear scan.

A trial also compared bounded interference coloring after linear scan on integer procedures
with nested loops, calls and spills. It left the `sroa_alias` executable byte for byte unchanged.
Keep the existing gate.

On CPU 3 of the Xeon E-2388G, the partial coloring removed three loop-carried stack homes
from `json_scan` compared with `4ead986d`. User instructions fell from 459.24 to 362.18 million.
In 21 rounds under concurrent load, the paired median cycle saving was 8.14%.
The older coloring and the partial coloring had similar paired cycle counts in that series.
The `cfg_dfa` and `threaded_vm` executables match `4ead986d` byte for byte.

When a table index reads through the old address, put that load before a pure increment
that produces the address for the outgoing edges. This lets both addresses share a register.
Do not move the load or change the order of effects.

For table selection, compare a relative entry plus an add with a direct pointer load.
Keep relative entries when the output cannot represent a relocatable code pointer.
For a byte index, compare a guard with filling the remaining entries with the default
target. The full table ran slower in the interpreter and increased its executable by 32 KiB.

Extending an integer load directly to the signedness of its sole same-width user saved
instructions in the interpreter. It did not save cycles, so keep the original selection.
Compare a branch and conditional move when a select feeds the address of the table
index load. A predicted branch can let the load start before the comparison resolves.

Give a small loop's jump-table dispatch more than one machine branch address.
Copy the dispatch after its back-edge phi moves. This lets the indirect predictor
learn the next target separately for each predecessor. Keep one table and limit
the number of copies per procedure.
Require enough copies for at least half the incoming paths. With 40 predecessors and a budget of 12,
`expr_vm` grew by 360 text bytes and took 0.81% more cycles in 15 pairs on CPU 15.
With 14 predecessors, `interp` took 10.15% fewer cycles and won all 15 pairs.
After the phi moves, reload spills from their allocated homes. Clear the scratch
cache at the start of the copy. Replay the header's folded instructions and its
adjacent load-and-shift selection so the original allocation remains valid.
Count table address patches separately from tables. Each emitted dispatch adds
one patch, including when it reuses an existing table.

The original interpreter stored its next address before dispatch and often loaded it in a
separate edge block. Scheduling the index load first lets the address update share the
old register. The table then skips the empty edge block. A conditional move still put
the selected address behind the comparison. A branch removes that dependency when
one input already holds the result register.

The original DFA spilled four of five outer-loop values. Exact interference placed all of
them in registers. A table of pointers removed the load and add as separate instructions.

On the Xeon E-2388G, compare the candidate with `bec7caf3` and Clang 18.1.8
(`-O2 -march=x86-64`). Run on CPU 4 with ASLR off. Rotate the run order across
21 stack positions, spaced by 16 bytes. All outputs match. Cycles and instructions
are user-mode medians, in millions. Ratios compare paired runs.

| Program | Reference cycles | Candidate cycles | Clang cycles | Candidate vs reference | Candidate vs Clang | Wins vs Clang |
|---|---:|---:|---:|---:|---:|---:|
| `threaded_vm` | 151.84 | 114.13 | 129.10 | −24.85% | −11.59% | 21/21 |
| `cfg_dfa` | 515.63 | 442.15 | 446.75 | −14.31% | −0.86% | 20/21 |

Instruction counts fell from 353.41 to 264.00 million on the interpreter and from
747.34 to 596.48 million on the DFA. Clang used 370.94 and 584.31 million.

## Bounded byte-pattern counts

Count sixteen consecutive starts in parallel when the scalar loop tests a chain of
constant bytes and increments its only other loop value on a full match.
The first byte load must run at every start. Every other load must read that same
address plus a proven constant offset. The chain cannot contain a check, an effect,
or an exit other than the common latch.

End the vector loop before any lane or offset needs a byte outside the mandatory
first loads. Keep the scalar loop for the remaining starts. This proof uses neither
allocation padding nor a read that is conditional in the scalar loop.
Count all matching lanes, including overlapping matches.

The dispatch allocator can color integer intervals when a procedure also has
vector intervals. Leave the vector homes in the linear scan. Compare only integer
spill costs and keep the scan when it has split an interval.

On CPU 1, compare with `61d0d2d8` on baseline amd64. Rotate the run order across
13 stack positions, spaced by 16 bytes with ASLR off. All outputs match.
The table gives paired median changes from the reference.

| `words` | User cycles | User instructions | `main` bytes | Cycle wins |
|---|---:|---:|---:|---:|
| Reference | — | — | 2,151 | — |
| Vector count | −9.11% | +12.29% | 2,580 | 12/13 |
| Vector count with integer coloring | −17.26% | −8.92% | 2,456 | 13/13 |

With vector counting alone, the tokenizer spills two integer values.
Preserving integer coloring reduces cycles by a further 8.88% in paired runs.
The common-prefix loop in `lz` can exit at the first mismatch. Its limit alone
does not prove that both memory ranges are readable. The `lz` executable is identical.

On the same CPU, compile with two threads and no cache. Over five paired release
builds of the same compiler sources, user instructions rise by 0.13% with vector
counting and 0.29% with integer coloring. Paired user cycles rise by 3.35% and
3.04%, respectively. An earlier series found changes of −0.78% and +0.68%.
Over 13 paired builds of `words`, the respective changes are −0.98% and +0.50%
in user cycles, and −0.82% and +2.67% in user instructions.

## Byte interval branches on amd64

The lexer in `words` reads each byte once but uses two comparisons to classify it.
For an unsigned byte and ordered constant bounds, subtract the lower bound and compare the low byte with the interval width.
Unsigned underflow puts all bytes below the lower bound above the interval width.
Use one conditional branch in release when the upper comparison is the only work on the second edge.
Both failure edges must lead to the same block. Preserve the success edge and its allocation.
Keep the original comparisons if the success block reuses their flags.

The same selection applies to two branches that exit on a byte below or above the interval.
Normalize the in-range edge before choosing a fall-through. Keep the existing blocks and phi inputs.

## Byte classification with multiple destinations

A long comparison tree can classify one byte with a table instead of walking several conditional branches.
Use the existing switch representation when the tree covers enough distinct destinations.
Enumerate the complete byte domain so no guard or arithmetic offset is necessary.
Use the register of a zero-extending byte load directly as the table index.
Merge blocks with a single predecessor. Move at most one nontrapping addition or subtraction before the dispatch.
This keeps speculation bounded when comparison groups carry different scalar loop state.
Preserve comparisons with other uses.
Leave switch targets with phis to the existing chain rules.

An alternative for the text generator replaced `rep movsb` for one to sixteen bytes with two scalar loads and stores.
The three size tests added about 3.5 million branch misses per run. Do not select this alternative for dynamic lengths.

On the Xeon E-2388G, the interval branch reduced paired median user cycles by 4.14% over 13 stack positions.
The candidate won 11 pairs. The separate medians were 592.73 million for the baseline, 566.97 million for
the candidate, and 497.38 million for Clang 18.1.8 at `-O2 -march=x86-64`. All results matched.
The emitted tokenizer still reloads spilled loop state. The interval rule does not change allocation.

A second run over 21 stack positions confirmed a 3.84% paired reduction for `words` (20 wins).
The reference, candidate and Clang medians were 570.91, 548.91 and 480.00 million cycles.

## Fusion of a local append chain and its reader

An append chain can build a short prefix of a private stack array. Each branch appends at most one element.
When the next loop reads the prefix in order, place one copy of the loop body on each append edge.
Keep the append conditions and the order of the consumer's memory effects. Remove the array and the loop index.

Require a zero initial count, unit increments, and a chain of branches that skip or append one element.
Require integer operations that cannot trap between appends. A later append cannot read memory that the consumer changes.
Check the entire procedure for additional uses of the scratch slot and the count. Bound the number of copies and the body size.
The capacity must cover all possible appends. The consumer must read each index once and must have no other entry or exit.
Carry its accumulator through the same joins as the append chain. An empty prefix retains its initial accumulator.

An experiment folded an adjacent nonvolatile byte load into its only branch.
It saved 46 million instructions on BFS, but used 3.06% more user cycles than fusion alone. Keep the separate load.
Fold a full-width address addition into a cloned byte load in the same block. This removes the address temporary
when the load is its only use. Keep the width of the address arithmetic.

On CPU 2, the reference at `bec7caf3`, the candidate, and Clang 18.1.8 took median user cycles of
1,218.65, 987.47 and 1,009.47 million, respectively. All 15 runs per executable produced the same checksum.
The candidate reduced paired median cycles by 19.13% against the reference (15 wins) and by 2.40% against Clang (13 wins).
Clang used `-O2 -march=x86-64`. Each set used the same stack padding for all executables, with ASLR off.

## Extracting bits from a reconstructed word

Follow the demanded bits of an extraction through masks and disjoint insertions. If they reach the matching
insertion, cancel its left shift against the extraction. Keep the extraction's mask or sign extension.
If the extraction reaches the original word, keep the existing policy for reads of the final reconstructed value.
Forwarding such a read can extend the lifetime of the original word without removing any operation.

## Baseline amd64 bit scans

On baseline amd64, bit scans set the zero flag when the source is zero. Consume this flag with a conditional move
before any flag-setting instruction. The zero result must equal the operand width, regardless of the undefined
destination of a scan on zero.

## Repeated affine loop updates

When a loop applies the same wrapping multiply and add twice, express the next loop state from the header state:
`(x * a + b) * a + b = x * (a * a) + (b * a + b)` modulo the word width.
Keep intermediate results with other uses. The two updates then run independently when both results are needed.
Only rewrite a same-block pair that feeds the header phi and whose second product has one use.
The pair can execute before the back-edge block. Its operands already dominate the rewritten instructions.

## Bit operation measurements at bec7caf3

Measure user cycles on the Xeon E-2388G, CPU 9. Disable ASLR and alternate the order over 21 stack positions, 16 bytes apart.
Compile the original C sources with Clang 18.1.8 at `-O2 -march=x86-64`. Use release and two threads for Formula.
Both programs print the same results. Report independent medians in millions of cycles and the median of paired ratios.

| Program | Reference | Candidate | Clang | Paired change from reference | Wins |
|---|---:|---:|---:|---:|---:|
| `bitpack` | 462.74 | 453.98 | 412.63 | -1.76% | 12/21 |
| `bitfield_packet` | 250.68 | 237.71 | 233.22 | -5.30% | 15/21 |

`bitpack` used 2.56% fewer instructions and remained 11.32% above Clang in the paired cycle comparison.
Its decode loop still guards variable shifts and reloads the checksum from the frame.
`bitfield_packet` used 3.30% fewer instructions. It won 11 of 21 pairs against Clang, with a paired change of -0.68%.
The independent medians favor Clang. A preliminary series also favored Clang, so the results do not establish an advantage.
A shift-and-subtract selection for constant multiplication gave no clear incremental cycle gain. Keep `imul` for that form.

## Scalar floating-point memory operands

Scalar floating-point arithmetic can use an adjacent ordinary load as a memory operand on baseline amd64.
Require that the loaded value is the right operand and has one use. Keep the operand order, access width,
and volatile loads. An adjacent load needs no alias proof or speculation, and its address registers still
hold the same values. Materialize the left operand in the result register before executing the operation.
Classify candidate pairs by operation before using their value IDs. Integer scaled additions encode
adjacency in bit 31. A floating-point select still needs the ordinary comparison that supplies its condition.

For an f64 right operand that needs a full 64-bit immediate, use an instruction-relative reference
to its exact bits in read-only data. Keep each literal local to its use and keep the original operand order.
The literal does not need a register or change the lifetime of any value.
Keep the immediate form after an integer-to-float conversion. The immediate can enter a register
while the conversion runs. In the measured dispatch loop, the memory form changed only this case
and shifted the following handlers. The cycle measurements do not separate these two effects.

On the Xeon E-2388G, run the unchanged programs on CPU 1 against `f96d2fb0` and Clang 18.1.8
(`-O2 -march=x86-64`). Rotate the order across 21 stack positions, spaced by 16 bytes with ASLR off.
All checksums match. The cycle and instruction columns are user-mode medians, in millions.

| `ecs_soa` | Cycles | Instructions | `step_physics` bytes | Change from previous form | Wins |
|---|---:|---:|---:|---:|---:|
| Reference | 264.61 | 771.42 | 956 | | |
| Adjacent loads | 257.09 | 743.89 | 943 | −1.89% | 17/21 |
| Adjacent loads and unrestricted literals | 247.87 | 637.93 | 817 | −4.00% | 19/21 |
| Clang | 219.86 | 508.11 | | | |

The combined change reduced paired median cycles by 6.48% against the reference.
It still took 11.62% more cycles than Clang in the paired comparison.
The `sroa_alias` executable is identical to the reference.
Its hot loop already promotes the aggregate fields and uses a pointer recurrence for the record stride.

With the conversion restriction, `expr_vm` reproduces the reference binary.
In the `ecs_soa` ELF object, `step_physics` uses 833 bytes. The entire object has 224 fewer text bytes,
160 more read-only bytes and 20 more PC-relative relocation entries. The object is 416 bytes larger.
The linked executable still uses 22,136 bytes and prints the reference checksum.
The whole-build cache reproduces the same executable. The procedure cache excludes floating-point IR
and only saves patches that target procedures.

Nine paired single-thread release builds of the compiler used the same sources and `--cache never`.
The unrestricted change used 0.05% more user instructions. The paired median used 2.57% fewer cycles,
but concurrent load varied across runs. These results do not establish a compilation speedup.

## Rejected loop constant sharing

The local float constant reuse at `fa09a106` removed 6.8% of the instructions in `ecs_soa`.
Fixed-stack runs on two cores reduced paired cycles by 1.63% and 2.01%.
Across 21 stack positions the integrated candidate increased paired cycles by 9.07% (10 wins).
Its executable matched the isolated candidate byte for byte. Keep this experiment off the release path.

## First experiment and acceptance

Use bounded, iterative analysis. Identify local estimates explicitly. On a cycle, unsupported input or exhausted budget,
report missing evidence rather than a zero cost or an invented dependency. Do not retain IR references after arena reset.
Contrast a serial chain with independent work. Check a loop with a recurrence, a call or memory barrier and register pressure.
Inspect real procedures from BFS, JSON scanning and ChaCha20 without changing the benchmarks.

Keep ordinary IR dumps and generated program bytes unchanged. Compare identical inputs with the reference compiler.
Use the [release gate](speed_budget.md#release-self-build-gate): at least 1,000,000 physical lines/s at the median,
16 threads on workhorse, compiler cache disabled. Report the last 24 and the number of passing builds.
At `91c30ffc`, 248,198 lines took 237.75 ms at the median (63/80 at the floor; last 24: 246.65 ms).
Check identical inputs separately so adding compiler source cannot buy a speedup.
Before changing code generation, compare results with C and use paired user cycles at multiple stack positions.
Keep instruction counts as diagnostic evidence. Reject a transformation that wins only on its own estimate.

## Whole-block comparison at 1168ebf5

The first rule compared the three boundaries around a pair. It recommended 82 swaps in the compiler.
A peak elsewhere in the block can make the local improvement irrelevant.
The whole-block rule recommended six swaps. In each case, the estimated integer peak fell by one.

| Procedure | Block | Current | Swapped |
|---|---:|---:|---:|
| `eval_const_u128` | b37 | 6 | 5 |
| `sys_list_fm_files` | b18 | 14 | 13 |
| `ir_cfg_compute` | b8 | 14 | 13 |
| `interpret_go_vectors` | b17 | 15 | 14 |
| `linux_start` | b4 | 8 | 7 |
| `dynamic_executable_file` | b86 | 51 | 50 |

Run `formula ir src/driver -O --cost` to reproduce the report.
Of 9,002 SSA inputs, 42 exceeded the analysis limits. One additional assembly declaration had no standalone SSA.
The debug and release compilers printed identical reports. All 43 test steps passed.
BFS, JSON scanning and ChaCha20 had no winning pair in the inspected procedures.
Their ordinary release dumps and executables matched `91c30ffc` byte for byte.
The six estimates do not establish fewer spills or faster execution.

### Release throughput on workhorse

Compare the Linux amd64 release fixed points at `91c30ffc` and `1168ebf5`.
Use 16 threads and `--cache never`. Alternate the order and discard 60 warm-up pairs per row.
Compare every output with its single-thread reference. The candidate builds 248,654 lines and the reference builds 248,198.

| Input | Reference median (ms) | Candidate median (ms) | Candidate wins | Candidate at floor | Candidate last 24 (ms) |
|---|---:|---:|---:|---:|---:|
| Self-build, first series | 251.35 | 251.00 | 37/80 | 21/80 | 251.05 |
| Reference sources and library | 262.50 | 260.70 | 40/80 | 16/80 | 250.60 |
| Self-build during another compiler suite | 541.20 | 541.65 | 40/80 | 1/80 | 556.95 |
| Self-build, reserved interval | 249.50 | 249.30 | 36/80 | 30/80 | 249.10 |

In the reserved interval, the candidate reached **997,409 lines/s**. It missed the median limit by 0.646 ms.
The reference also missed its limit, with 33 of 80 builds at the floor.
The paired median favored the reference by 0.65 ms. The two independent medians do not establish a speedup.
On identical inputs, both compilers reproduced the reference binary.
Two single-thread runs each on CPU 4 used 10,450,877,449–10,450,882,327 user instructions for the reference
and 10,450,864,145–10,450,869,907 for the candidate. Keep the report opt-in. The throughput gate remains open.

## Full unrolling of short SIMD loops

The baseline AoSoA tile loop runs two four-lane iterations. Clang emits one straight-line body per tile.
Use the existing full-unroll budget for straight-line SIMD bodies with constant bounds and a positive constant step.
For a step greater than one, require 64-bit induction arithmetic and an exact final step to the limit.
Compute the distance in unsigned arithmetic after checking the endpoint order in the comparison's signedness.
Each iteration then stays in range, even when a signed induction crosses zero. Leave narrower inductions as loops.
Keep the existing step-one rule for scalar unrolling and rotation. Bound whole-procedure checks of compare uses.

Clone each iteration in order. This removes loop control without moving loads, stores or traps across iterations.
The optimization does not need disjoint addresses or different floating-point rules.
After constant folding, fold the constant index of a cloned vector access into its displacement when it fits.
Leave scalar and pre-existing vector addresses to the existing address fold. A global constant-index fold also changes
unrelated scalar code, such as the array loads in BFS.

Keep a vector broadcast in a nested loop's entry block when the enclosing loop contains a non-pure call.
Hoisting it across the enclosing back edge can extend its lifetime across a call on an unrelated path.
In the AoSoA integrator, that change trades one broadcast per tick for reloads in every tile.
The entry block keeps the broadcast outside the nested loop, where repeated use matters most.

## Packed minimum and maximum

Use the existing f64 SLP pass to group independent minimum and maximum chains.
Start a min/max reduction only from like min/max inputs. Other roots can compete
for the arithmetic that the two chains share.

Keep the second operand on a tie or an unordered comparison in each lane.
Keep the scalar reduction in its original operand order. Keep min/max pairing
off on targets that contract multiply-add, where packing can change fusion.
Use the same operand rule in the interpreter and in scalar legalization.

Extract the high lane first so the low lane can reuse the packed register.
Write the full register when the high lane has a distinct destination.
A partial write can depend on the unused high half from the previous iteration.

Compare release output with `c5943db3` on CPU 5 of the Xeon E-2388G. Rotate the
run order over 13 positions with ASLR off and 16 bytes between stack positions.
Report median paired changes and the sum of ELF function sizes.

| Program and change | User cycles | User instructions | Function bytes | Cycle wins |
|---|---:|---:|---:|---:|
| `ray_bvh`, min/max packing alone | +1.61% | +5.13% | 8,426 → 8,366 | 6/13 |
| `ray_bvh`, extraction changes after packing | −4.67% | −9.77% | 8,366 → 8,312 | 9/13 |
| `ray_bvh`, combined | −3.06% | −5.14% | 8,426 → 8,312 | 11/13 |
| `nbody`, extraction changes | +0.06% | 0.00% | 8,240 → 8,240 | 3/13 |

The `mandelbrot` executable is unchanged. Baseline, v3 and v4 builds keep
the reference outputs. The native and interpreted tests preserve the second
operand's bits on signed-zero ties and unordered inputs.

Compile the same release driver with two threads pinned to CPU 5 and
`--cache never`. Over seven rounds, min/max packing changes paired compiler
instructions by −0.002%. The extraction changes reduce them by a further
0.055%. The integrated candidate changes paired elapsed time by +0.30%,
user cycles by −0.43%, and user instructions by −0.05%.

## Packed terms in an ordered sum

After scalar unrolling, pair adjacent terms of the form `(numerator / denominator) * element`.
Use two f64 lanes when the numerator is shared and the two elements are adjacent ordinary loads.
The packed divider replaces two scalar divisions. Packing the denominators and extracting the second term cost shuffles.
Keep both scalar additions in their original order. Do not start a second accumulator, contract or approximate any operation.

Require single uses of the divisions, products, loads and intermediate sum.
Reject effects or other memory reads between the paired operations. A bounds check, a call or a store keeps the scalar form.
Require native packed division and multiplication. Leave targets with multiply-add contraction on the existing path.
Reuse loop-invariant motion and value numbering for the new broadcasts, so each turn need not pack the same numerator again.
In a block with paired terms, reuse an existing integer sum when a cloned instruction adds a constant lane offset.
Limit that rewrite to 64-bit addition, where regrouping preserves the result modulo 2^64.

On the Xeon E-2388G, compare with `bec7caf3` on CPU 5 across 21 stack positions, with ASLR off.
Clang 18.1.8 uses `-O2 -march=x86-64`. Both Clang and the reference emit scalar divide in the inner loop.
The candidate emits two packed divisions and four scalar additions per unrolled turn.
All three executables print `1.274224152229`. The medians are 706.62, 652.63 and 645.25 million user cycles
for the reference, candidate and Clang. The candidate wins all 21 pairs; the median paired reduction is 7.65%.
The median user instruction count falls from 2.681 to 2.301 billion.
`ecs_soa` and `matmul` keep the reference binaries. The first loop has indirect reads across position updates.
The second already uses packed multiplication and addition.

## Full unrolling of short dependent loop nests

Give a leaf call a separate 160-instruction inline budget when it receives a stack slot and a constant.
Inlining exposes constant arguments and fixed slice lengths without adding a procedure.
Keep the ordinary budget at all other call sites. Do not extend the budget on targets that contract multiply-add.

For a short counted natural loop containing another loop, plan a straight-line trace from its preheader.
Use incoming phi values and constant integer arithmetic to decide each branch. Apply phi assignments in parallel.
Require one entry, one exit, no call and no use of a loop definition outside the region.
Bound both the number of instructions visited and the number of values emitted.
Finish the proof before changing an edge. Copy loads, stores, checks and floating-point operations in order.

Run the trace after SLP so short loop bodies keep their vector operations. Avoid a new round of load forwarding:
forwarded stores can keep unrelated values live across many copies of a body. Skip the trace on targets that
contract multiply-add, where moving definitions into one block can expose new fusions.

### Measurements at 61d0d2d8

Use CPU 5 of the Xeon E-2388G, baseline amd64 and two compiler threads. Disable ASLR and alternate
the order over five stack positions, spaced by 16 bytes. Compare user cycles and instructions in pairs.
All outputs match. The percentages below are medians of the five paired changes.

| Program and change | Cycles | Instructions | Cycle wins |
|---|---:|---:|---:|
| `nbody`, call-site inlining alone | −5.38% | −3.45% | 5/5 |
| `nbody`, early trace with load forwarding | +3.02% | −3.75% | 1/5 |
| `nbody`, late trace and call-site inlining | −18.59% | −21.92% | 5/5 |
| `spectral`, extract the high lane first | +0.33% | −3.48% | 1/5 |
| `spectral`, also hoist an integer offset | −6.25% | −6.95% | 3/5 |

In an earlier, faster series, the late trace reduced `nbody` cycles by 6.58% and won all five pairs.
Keep the late trace. Its `main` grows from 2,196 to 5,060 bytes. The executable stays at 21,752 bytes.
Hoisting the SLP pair alone and folding its scalar inputs into a packed load showed no stable gain between series.

In the earlier series, the offset form of `spectral` won three of five pairs with a 0.21% cycle reduction.
Keep the existing divider and extraction order. The final `spectral` executable is identical to the reference.
The packed divider still computes two quotients per instruction. No alternative changes division precision.

Measure the corresponding release program builds with `--cache never`. Use the same CPU and pairing order.
The early trace and SLP trials for `nbody` use a separate set of five pairs.

| Program and change | Build cycles | Build instructions |
|---|---:|---:|
| `nbody`, call-site inlining alone | +7.77% | +10.62% |
| `nbody`, early trace with load forwarding | +27.85% | +45.18% |
| `nbody`, hoist an SLP pair | −2.61% | +0.47% |
| `nbody`, load the SLP pair directly | −7.59% | +0.10% |
| `nbody`, late trace and call-site inlining | +15.17% | +24.13% |
| `spectral`, extract the high lane first | +4.51% | +11.02% |
| `spectral`, also hoist an integer offset | +8.56% | +11.77% |

The median `nbody` build uses 14.99 million cycles for the reference, 16.06 for inlining and 17.49 for both changes.
On the identical release compiler sources, the paired instruction change is +0.003% for the inline budget
and +0.080% for both changes. Concurrent load varied, so the compiler build cycle counts do not establish a speed change.

## Measured code generation at f57a9e82

Compare the release compilers at `81d87b0d` and `f57a9e82`. Use the original 32 benchmark sources.
Build C with Clang 18.1.8, `-O2 -march=x86-64 -lm`. Build Formula with `--release --cache never` on baseline amd64.
Check each output against C. For each changed program, measure user cycles on CPU 15 with ASLR off.
Alternate the order and move the stack by 16 bytes at each of 13 positions.
The integrated executables match the separately measured candidates byte for byte.
Report independent medians in millions of cycles. The change is the median of paired ratios.

| Program | Reference | Candidate | Clang | Change | Wins |
|---|---:|---:|---:|---:|---:|
| `aosoa_particles` | 124.74 | 115.72 | 113.66 | -7.54% | 11/13 |
| `cfg_dfa` | 528.27 | 517.66 | 444.77 | -2.12% | 12/13 |
| `bigint_mul` | 123.93 | 123.78 | 114.98 | -0.11% | 10/13 |
| `chacha20` | 666.69 | 659.48 | 547.66 | -1.09% | 11/13 |
| `sha256` | 1201.16 | 1198.18 | 1062.52 | -0.08% | 8/13 |

All 32 results matched C. The other 27 Formula executables were identical to the reference.
Treat the small changes for bigint multiplication and SHA-256 as inconclusive.
A second run under concurrent load had large variations, including on the C controls.

- Short SIMD loops benefit from full unrolling and folding the cloned vector indices.
- A jump table needs no guard when all incoming indices fit. An unknown first iteration still needs the guard.
- A memory update pays when it avoids reloading a spilled address. The broader rule slowed `hash` by 0.31%.
  Restricting the rule restored the original binary for `hash`.
- Reject the shared digit offset in `json_scan`. It reduced instructions by 2.65% but increased paired cycles by 1.09% over 21 positions.
- Keep the scheduling experiment at `af457088` separate. It eliminated a spill in the dedicated test but changed none of the 32 executables.
  A single compiler build used 0.75% more instructions. A lower block peak alone does not justify a full liveness walk.

The five changed programs also matched C at x86-64-v3. The particle benchmark assumes at most eight lanes per tile.
At x86-64-v4 its explicit loads and stores use 16 lanes for eight-element columns.
Both compilers return the same incorrect checksum on that input. Exclude that CPU level from particle timing.

### Eight-element column and explicit vector width

The AoSoA timing above uses **baseline x86-64, SSE2, four f32 lanes**. It says nothing about v4.
The tile has eight entries. The raw pointer cast checks the starting element, not the extent of the vector.

Reproduce with a 16-element backing array initialized to zero. Pass its first eight elements as a slice to a non-inlined procedure.
Use a full backing array so the probe can inspect the next eight elements without leaving the allocation.

```formula
Vector :: #simd[auto]f32
write_first :: #force_no_inline proc(column: []f32) {
    intrinsics.unaligned_store((^Vector)(&column[0]), Vector(f32(1)))
}
```

With bounds checks enabled, the store writes 4, 8 and 16 elements on baseline, v3 and v4 respectively.
Both compilers gave those counts in debug and release. Replace the first line of the body with
`window := column[:len(Vector {})]` and apply the store to `&window[0]`.
Both compilers then trap before the v4 store: `slice bound 16 is out of the bounds 0..=8`.
The original benchmark violates the vector width precondition. The checked slice keeps its guard.

### Compiler qualification

The zero-C bootstrap and all 43 Linux test steps passed. The Windows release fixed point matched with two threads and one.
The five targeted Windows suites passed 49 checks. The differential fuzzer reported no findings for seeds 121700 through 123699.

Compare `81d87b0d` with `f57a9e82` on workhorse, compiler cache disabled. Use the same alternating order as above.
Keep 80 pairs after 60 warm-up pairs for the 16-thread release compiler rows. Keep eight pairs after two warm-ups elsewhere.
Check every output against the corresponding single-thread image. Compare the single-file objects against the original corpus references.

| Input | Mode | Threads | Reference (ms) | Candidate (ms) | Candidate wins |
|---|---|---:|---:|---:|---:|
| Self-build | release | 16 | 251.65 | 251.45 | 41/80 |
| Reference sources and library | release | 16 | 249.00 | 247.35 | 55/80 |
| Self-build | debug | 1 | 661.40 | 660.95 | 2/8 |
| Self-build | release | 1 | 1247.30 | 1194.10 | 4/8 |
| Self-build | debug | 16 | 183.45 | 184.80 | 4/8 |
| Single file | debug | 1 | 991.55 | 959.65 | 7/8 |
| Single file | release | 1 | 1107.45 | 1075.15 | 5/8 |
| Single file | debug | 16 | 299.00 | 293.55 | 5/8 |
| Single file | release | 16 | 312.75 | 307.10 | 5/8 |

The common input reached 1,005,272 lines/s on 248,654 lines (55/80 at the floor; final 24 median 248.20 ms).
The self-build reached 989,533 lines/s on 248,818 lines (19/80 at the floor; final 24 median 251.25 ms).
The self-build missed the release gate by 2.632 ms. The common-input result does not replace that gate.
The single-file debug improvement was most consistent with one thread. The other short series do not establish stable gains.

## Qualification at 11af47c7

The release compiler passed the zero-C bootstrap, all 43 Linux steps and differential seeds 123700 through 125699.
All 32 baseline programs matched Clang. Relative to `6b23dfb6`, only `words` changed its executable.
The release checksum was `d0ab388545e1938868adffcc7bd732b110c28b291191ce8b850c7bbe167bac38` (SHA-256).

The shared syntax copy cursor and cached macro sizes reduced median paired cycles for single-threaded
`check src/driver --release` by 2.68% (15 of 21 pairs). This is a phase result.
The intermediate self-build at `092636bf` took 253.90 ms against 253.55 ms at `6b23dfb6`.

After adding byte interval selection, alternate 16-thread release self-builds with `6b23dfb6` on workhorse.
Disable the cache, discard 60 warm-up pairs, and check each binary against its own single-thread build.
On 248,883 lines, the median fell from 250.65 to 249.35 ms (48/80 wins, paired median saving 0.50 ms).
The final 24 median was 247.90 ms. Only 37 of 80 builds reached one million lines/s.
The full median reached 998,127 lines/s and missed the gate by 0.467 ms.

## Private name filter at 935ce5e7

Use the release compiler to build the same 248,886 lines at `935ce5e7` with 16 threads and no cache.
Compare the compiler at `11af47c7` against the new fixed point. Alternate the order and discard 60 warm-up pairs.
For each mode both compilers produced the same bytes as the single-thread reference.

| Output | Reference (ms) | Candidate (ms) | Wins | Final 24 (ms) | At floor | Lines/s |
|---|---:|---:|---:|---:|---:|---:|
| Debug | 183.60 | 183.55 | 36/80 | 183.45 | 80/80 | 1,355,958 |
| Release | 239.75 | 238.10 | 58/80 | 248.10 | 66/80 | 1,045,300 |

The release paired median saving was 1.45 ms. The debug series shows no clear improvement.
Both release compilers reached the floor in this series. Do not attribute the difference between sessions to the filter.
All 43 Linux steps passed. The differential fuzzer reported no findings for seeds 125700 through 127699.
The 32 benchmark executables matched those at `11af47c7` byte for byte.

## Load adjacent bytes as one word

When four unsigned bytes form a big-endian word, load exactly those bytes and reverse the word.
Require the same base, index and scale, consecutive offsets, zero extension and shifts of 24, 16, 8 and 0.
Check the instruction order in one block. Do not cross a store, a call, a check or a volatile read.
Preserve any other uses of the original values. Limit the search and insertion cost to small blocks.

## Count disjoint byte comparisons

The sign bits of a byte equality already encode the mask of its normalized Boolean lanes.
If several comparisons test the same vector against distinct bytes, no lane can match twice.
Combine their full masks before counting bits. Preserve repeated comparisons and other inputs.
Bound the proof by the number of comparisons and the size of the block.

## First comparison below one on the full suite

At `4ead986d`, the geometric mean of the 32 paired cycle ratios was 0.99606.
The earlier run at `bec7caf3` gave 1.04064. These are separate comparisons to Clang, not paired compiler revisions.
Formula had the lower median ratio in 11 programs. Without `simd_scan`, the geometric mean was 1.03003.
The overall result depends on the workload mix. Do not treat differences near one as a reliable lead.

Use the Xeon E-2388G, CPU 15, and the unchanged sources. Compare baseline amd64 Formula release
with Clang 18.1.8 at `-O2 -march=x86-64 -lm`. Disable ASLR, clear the environment and vary stack padding
by 16 bytes across nine pairs per program. Alternate execution order. Check every output against the C result.
The cycle columns give independent medians in millions. The last column gives the median of the nine ratios.

| Program | Formula | Clang | Formula / Clang |
|---|---:|---:|---:|
| aosoa_particles | 114.04 | 113.68 | 0.9985 |
| bfs | 984.98 | 1016.54 | 0.9710 |
| bigint_mul | 123.73 | 115.07 | 1.0756 |
| bitfield_packet | 124.03 | 108.17 | 1.1463 |
| bitpack | 221.59 | 205.39 | 1.0792 |
| cfg_dfa | 441.83 | 445.36 | 0.9929 |
| chacha20 | 660.43 | 547.82 | 1.2031 |
| ecs_soa | 272.06 | 228.07 | 1.1940 |
| expr_vm | 118.11 | 130.72 | 0.9025 |
| fannkuch | 676.01 | 709.73 | 0.9522 |
| graph_dijkstra | 509.46 | 464.63 | 1.0893 |
| hash | 513.46 | 474.91 | 1.0834 |
| interp | 1526.63 | 1476.43 | 1.0337 |
| json_scan | 164.68 | 158.50 | 1.0419 |
| knucleotide | 1003.55 | 1012.87 | 0.9965 |
| lz | 748.01 | 688.24 | 1.0921 |
| mandelbrot | 775.43 | 755.92 | 1.0258 |
| matmul | 131.47 | 132.96 | 0.9890 |
| nbody | 1009.80 | 1000.65 | 1.0123 |
| nqueens | 662.55 | 745.86 | 0.8875 |
| ray_bvh | 758.71 | 692.83 | 1.0969 |
| regpressure | 715.28 | 674.94 | 1.0605 |
| rel_tree_walk | 1149.32 | 1147.55 | 1.0090 |
| sha256 | 1169.61 | 1060.15 | 1.1034 |
| simd_scan | 282.04 | 799.25 | 0.3522 |
| slice_simd_saxpy | 273.78 | 274.15 | 1.0001 |
| sort | 1423.04 | 1395.17 | 1.0207 |
| spectral | 664.72 | 658.89 | 1.0033 |
| sroa_alias | 127.83 | 117.51 | 1.0868 |
| threaded_vm | 114.13 | 129.17 | 0.8839 |
| trees | 180.20 | 210.07 | 0.8582 |
| words | 563.33 | 487.23 | 1.1477 |

## Interval exchange under loop pressure

A linear scan can evict a value for one temporary even when several disjoint values fit better in that register.
After the release scans, revisit a nested loop whose header defines a phi and its back-edge operand.
At least one must spill. Only exchange intervals in integer procedures without interval splits.
Keep allocations outside that block fixed. A procedure-wide exchange can spill one whole loop to benefit another.
For each register, compare the resident intervals with the spilled intervals that can use it.
Use weighted interval scheduling to select a compatible sequence for the entire register.
Keep the existing sequence on a tie. Use fixed bounds for the procedure size and the number of sweeps.

A loop header and its back-edge operand can share a location when their live intervals do not overlap.
The back-edge copy runs every iteration. Count it separately from transfers at loop entry and exit.
For a spilled pair, reserve the earlier interval's slot at the later interval's start.
The gap remains available to other spills that end before the reservation.

Only exchange registers in the allocator's ordinary pool. The selector keeps its scratch registers.
An opcode alone does not determine which scratch registers an instruction writes.
A reload, a rematerialized operand or a folded instruction can write another scratch register.
Reuse a cached spill only when the other operand already has a register and the ALU operation can use either operand as its destination.

The discarded scratch-loan prototype reduced median paired ChaCha20 cycles by 8.21% against `bec7caf3`.
Measurements ran on CPU 1 of the Xeon E-2388G.
The candidate won all 13 pairs. The independent medians were 659.13 million for the reference,
605.08 million for the candidate and 547.54 million for Clang 18.1.8 at `-O2 -march=x86-64`.
The candidate lost all 13 pairs against Clang. Each execution produced the same checksum.
The disassembly has 27 stack references between the first and last rotations for the reference,
17 for the candidate and 8 for Clang.

Reject exchanging intervals across the whole procedure. That form took 10.10% fewer cycles in ChaCha20
but increased the user instruction count in `bigint_mul` from 530 million to 1,556 million.
With the exchange confined to the loop header, `bigint_mul` and `regpressure` keep their reference executables.
On the same compiler sources, a single-threaded release build uses 0.085% more user instructions
at the median of three pairs.

Without the loans and the new cache rule, the ChaCha20 executable matches `bec7caf3` byte for byte.
With the restricted cache rule, ChaCha20 has 19 stack references and uses 2.79% fewer paired cycles.
The median cycle counts were 897.11 million for the reference, 873.86 million for the candidate
and 722.59 million for Clang. Use 13 execution sets on CPU 1, with ASLR off and 16 bytes between stack positions.
The paired changes for `nqueens` and `words` were +0.17% and +0.79%.
The `words` executables match, and the `nqueens` instruction counts match within a few instructions.

The pressure test in `tests/opt_regalloc_pressure.fm` compares all 18 values against `#run`.
The release allocation puts the three permuted phis in distinct stack slots and copies them in a cycle.

## Integrated comparison at 476ce103

The release compiler has SHA-256 `b26ce07972a3da14166b1d9f1791811bb7dbdf5a8fe672d29dbc5ec6683c0df5`.
Formatting the flag in `de132100` reproduced the same binary.
Use the earlier Clang protocol with eleven stack positions instead of nine.
The two compilers produced the expected output in all 704 executions.
The geometric mean of the paired median ratios was 0.97939. Formula won 11 programs and 129 of 352 pairs.
The median program ratio was 1.01815. Excluding `simd_scan` gives a geometric mean of 1.01347.
The suite therefore meets the aggregate target but does not show a general lead over Clang.

As a sensitivity check, compute one geometric mean per stack position across the programs.
All eleven means fall between 0.97717 and 0.99070. Without `simd_scan`, all eleven fall between 1.01118 and 1.02545.
The change of direction follows the workload mix at every tested stack position.

| Program | Formula (M cycles) | Clang (M cycles) | Formula / Clang | Pairs won out of 11 |
|---|---:|---:|---:|---:|
| aosoa_particles | 113.73 | 112.87 | 1.0061 | 3 |
| bfs | 981.06 | 1015.05 | 0.9656 | 9 |
| bigint_mul | 123.77 | 114.96 | 1.0765 | 0 |
| bitfield_packet | 114.97 | 108.02 | 1.0649 | 0 |
| bitpack | 208.72 | 203.91 | 1.0248 | 0 |
| cfg_dfa | 442.19 | 445.36 | 0.9926 | 11 |
| chacha20 | 606.20 | 547.21 | 1.1070 | 0 |
| ecs_soa | 271.87 | 227.53 | 1.1943 | 0 |
| expr_vm | 117.88 | 131.97 | 0.8933 | 11 |
| fannkuch | 676.54 | 710.63 | 0.9508 | 11 |
| graph_dijkstra | 508.55 | 466.32 | 1.0916 | 0 |
| hash | 524.95 | 480.88 | 1.0843 | 0 |
| interp | 1524.35 | 1475.62 | 1.0340 | 0 |
| json_scan | 152.44 | 157.35 | 0.9693 | 11 |
| knucleotide | 947.39 | 946.56 | 1.0027 | 4 |
| lz | 744.05 | 681.82 | 1.0963 | 0 |
| mandelbrot | 773.85 | 755.28 | 1.0246 | 0 |
| matmul | 131.43 | 132.97 | 0.9888 | 10 |
| nbody | 1003.59 | 1002.09 | 1.0042 | 3 |
| nqueens | 664.25 | 744.87 | 0.8902 | 11 |
| ray_bvh | 757.04 | 689.53 | 1.0965 | 0 |
| regpressure | 717.15 | 674.00 | 1.0640 | 0 |
| rel_tree_walk | 1144.65 | 1135.02 | 1.0084 | 3 |
| sha256 | 1169.04 | 1058.50 | 1.1038 | 0 |
| simd_scan | 271.08 | 798.28 | 0.3392 | 11 |
| slice_simd_saxpy | 273.65 | 274.24 | 0.9980 | 8 |
| sort | 1418.63 | 1385.21 | 1.0243 | 0 |
| spectral | 653.31 | 645.66 | 1.0120 | 1 |
| sroa_alias | 127.58 | 117.23 | 1.0880 | 0 |
| threaded_vm | 114.11 | 129.12 | 0.8842 | 11 |
| trees | 142.80 | 209.29 | 0.6812 | 11 |
| words | 549.58 | 479.84 | 1.1445 | 0 |

The partial coloring kept the improved dispatch code in `threaded_vm` and `cfg_dfa` and recovered the JSON gain.
One level of recursion reduced cycles on `trees` at all thirteen positions against the previous Formula build.
The restricted register exchange and spill reuse also reduced ChaCha20 cycles at all thirteen positions.
The result still trails Clang by 10.70%. Fewer stack accesses did not eliminate that gap.

Reject the short literal experiment. Two overlapping word comparisons cost 1.15% more cycles in `words`.
Canceling a common base in two slice offsets removed the length check but did not reduce cycles.
On Mandelbrot, 28% fewer instructions gave only a 0.14% cycle reduction. Keep the existing code.
A separate prefilter for both recursion passes did not reduce self-compilation instructions.

## Throughput on 250,580 compiler lines

Compare the release compilers from `bec7caf3` and `476ce103` on identical sources.
Use `build src/driver --cache never` for the compiler and `build build/corpus.fm --emit obj --cache never`
for the single file of 1,000,000 lines. Select the optimization mode of the output, not of the compiler.
Pin single-thread runs to CPU 4. Alternate compiler order. Compare every output with its compiler's single-thread reference.
For the 16-thread driver runs, discard 60 warm-up pairs before the 80 measured pairs.
The other rows use seven pairs each. Time columns give independent medians in milliseconds.

| Input | Mode | Threads | Pairs | Reference | Candidate | Lines/s | Candidate wins | At least 1M lines/s |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| driver | debug | 1 | 7 | 665.30 | 668.60 | 374,783 | 0 | 0 |
| driver | debug | 16 | 80 | 184.80 | 185.25 | 1,352,659 | 39 | 80 |
| driver | release | 1 | 7 | 1222.90 | 1209.60 | 207,159 | 3 | 0 |
| driver | release | 16 | 80 | 241.90 | 241.75 | 1,036,525 | 37 | 68 |
| corpus | debug | 1 | 7 | 966.30 | 971.80 | 1,029,018 | 2 | 7 |
| corpus | debug | 16 | 7 | 295.00 | 298.20 | 3,353,454 | 2 | 7 |
| corpus | release | 1 | 7 | 1078.70 | 1101.30 | 908,018 | 3 | 0 |
| corpus | release | 16 | 7 | 309.20 | 312.30 | 3,202,049 | 2 | 7 |

The last 24 driver samples at 16 threads had medians of 185.50 ms in debug and 241.80 ms in release.
The paired median release difference was 0.40 ms slower than the reference. The data do not establish a compilation speedup.
The median met the release target. Twelve runs missed it. The earlier series under concurrent load at `4ead986d`
gave 280.55 ms against 276.05 ms for the reference. Do not compare these separate series as a compiler improvement.

The zero-C seed needs the score array bound at module scope. Moving the constants in `c8501373`
added two source lines and reproduced the measured release compiler byte for byte.

## Final qualification on 250,594 compiler lines

Fuzz seed 128876 exposed an invalid write to a procedure declaration, also reproducible with the reference compiler.
Revision `a854d508` rejects it with E5011. Across two 80-pair series on its own sources,
that revision had a median of 251.65 ms (995,772 lines/s) and met the release target in 56 of 160 builds.

Revision `b3c613b4` uses the empty symbol for noncandidate A2007 references and separates the selector check.
On the same sources, `check src/driver --release --threads 1` on CPU 4 used 0.17% more instructions
but 1.10% fewer cycles in the paired median. All nine pairs favored the new code in cycles.

Compare `a854d508` with `b3c613b4` on the latter's sources using the protocol above.
The first 16-thread release series gave 240.75 ms versus 241.60 ms, 49 wins and 74 builds at the target.
Its last 24 builds had a median of 241.50 ms. The second series gave 250.60 ms versus 251.35 ms,
53 wins and 39 builds at the target. Its last 24 builds had a median of 251.70 ms.
The second series alone gave 999,976 lines/s. The timer reports tenths of a millisecond.
Pool both series for the release row below. The paired median saving was 1.10 ms.
The median met the target, but 47 of 160 samples missed it.

| Input | Mode | Threads | Pairs | Reference (ms) | Candidate (ms) | Lines/s | Candidate wins |
|---|---|---:|---:|---:|---:|---:|---:|
| driver | debug | 1 | 7 | 685.50 | 677.40 | 369,935 | 4 |
| driver | debug | 16 | 80 | 184.55 | 184.30 | 1,359,707 | 44 |
| driver | release | 1 | 7 | 1272.80 | 1202.30 | 208,429 | 6 |
| driver | release | 16 | 160 | 242.65 | 241.55 | 1,037,442 | 102 |
| corpus | debug | 1 | 7 | 969.40 | 973.40 | 1,027,327 | 2 |
| corpus | debug | 16 | 7 | 297.20 | 297.40 | 3,362,475 | 4 |
| corpus | release | 1 | 7 | 1091.00 | 1098.90 | 910,001 | 0 |
| corpus | release | 16 | 7 | 312.40 | 312.10 | 3,204,101 | 4 |

All 43 Linux steps passed, including the zero-C bootstrap. The differential fuzzer found no faults
in seeds 127700 through 129699. The release compiler reproduced itself with 1 and 16 threads.
Its SHA-256 is `8c202a2da2666e80bd28f8c14e90c84a44ac6e85bedd125fb81122ac79bd842e`.
All 32 benchmark executables match those of the integrated comparison at `476ce103` byte for byte.
The Clang comparison above therefore applies to this revision.

## Four Clang references for f96d2fb0

Compare Formula release with Clang 18.1.8 and 21.1.8 at both optimization levels.
Use baseline amd64, CPU 15, disabled ASLR and ten stack offsets in 16-byte steps.
Rotate the five binaries through all positions, then reverse the order for the next five rounds.
All 1,600 executions matched the reference output. Concurrent prototype work makes these screening results.
The raw cycle and instruction log has SHA-256 `3bb25543b43b740bd6a2e2d407e08af9f48bea6e2eeb31fc274b3cfb68a22a56`.

Each cell gives the median paired ratio of Formula cycles to Clang cycles. Lower is better.
For each column, remove its three lowest ratios to calculate the trimmed geometric mean.

| Program | 18 -O2 | 18 -O3 | 21 -O2 | 21 -O3 |
|---|---:|---:|---:|---:|
| aosoa_particles | 1.00911 | 0.65031 | 1.01753 | 0.65127 |
| bfs | 0.96990 | 0.96402 | 0.97012 | 0.96039 |
| bigint_mul | 1.07717 | 1.07707 | 1.07701 | 1.07594 |
| bitfield_packet | 1.06409 | 1.06536 | 1.06447 | 1.06244 |
| bitpack | 1.02271 | 1.02210 | 1.03599 | 1.03822 |
| cfg_dfa | 0.98987 | 0.99255 | 0.98240 | 0.98251 |
| chacha20 | 1.11096 | 1.11268 | 1.10946 | 1.10972 |
| ecs_soa | 1.21120 | 1.20241 | 1.21283 | 1.20455 |
| expr_vm | 0.90061 | 0.89679 | 0.93862 | 0.93980 |
| fannkuch | 0.94454 | 0.95079 | 0.96932 | 0.96656 |
| graph_dijkstra | 1.09019 | 1.09021 | 1.10038 | 1.09929 |
| hash | 1.07900 | 1.08890 | 1.08325 | 1.08695 |
| interp | 1.03401 | 1.03551 | 1.03530 | 1.03557 |
| json_scan | 0.96285 | 0.95801 | 0.96454 | 0.94799 |
| knucleotide | 0.98015 | 1.00483 | 1.06234 | 1.06719 |
| lz | 1.09982 | 1.09148 | 1.09145 | 1.08800 |
| mandelbrot | 1.02572 | 1.03097 | 1.03204 | 1.03319 |
| matmul | 0.98685 | 0.98662 | 0.98279 | 0.98749 |
| nbody | 1.00451 | 1.00287 | 1.00987 | 1.43558 |
| nqueens | 0.88910 | 0.88908 | 0.86465 | 0.86405 |
| ray_bvh | 1.10712 | 1.10237 | 1.08866 | 1.09418 |
| regpressure | 1.06533 | 1.06247 | 1.05354 | 1.05445 |
| rel_tree_walk | 1.01382 | 1.01287 | 1.01584 | 1.01315 |
| sha256 | 1.10844 | 1.06065 | 1.15194 | 1.12119 |
| simd_scan | 0.34426 | 0.34473 | 0.34402 | 0.34356 |
| slice_simd_saxpy | 1.00064 | 0.99904 | 0.99993 | 1.00090 |
| sort | 1.02392 | 1.02571 | 1.02246 | 1.03047 |
| spectral | 1.00647 | 1.01081 | 1.01096 | 1.01022 |
| sroa_alias | 1.09363 | 1.09256 | 1.09312 | 1.09269 |
| threaded_vm | 0.88230 | 0.88252 | 0.88281 | 0.88199 |
| trees | 0.68121 | 0.69331 | 0.65712 | 0.69281 |
| words | 1.14166 | 1.14349 | 1.14303 | 1.14092 |
| Geometric mean | 0.98000 | 0.96640 | 0.98397 | 0.98124 |
| Wins | 11 | 12 | 11 | 11 |
| Trimmed geometric mean | 1.03255 | 1.02683 | 1.03920 | 1.04434 |
| Over 5% behind | 12 | 12 | 13 | 14 |

## Integrated cycles at 61d0d2d8

Use the same protocol and the same four Clang binaries as for f96d2fb0.
All 1,600 outputs matched. Concurrent experiments make this a screening run.
The raw log `gstage5-cycles.txt` has SHA-256 `54756cfe3e4c20483eb4a49014baac5f0ebc2544b003ff45844d115bf7967614`.
The diagnostic fix at cb7a8465 leaves all 32 executables identical.

| Program | 18 -O2 | 18 -O3 | 21 -O2 | 21 -O3 |
|---|---:|---:|---:|---:|
| aosoa_particles | 1.01598 | 0.65074 | 1.01672 | 0.64417 |
| bfs | 0.97284 | 0.96715 | 0.98155 | 0.97283 |
| bigint_mul | 0.93813 | 0.93912 | 0.92966 | 0.93243 |
| bitfield_packet | 1.06270 | 1.06350 | 1.06052 | 1.06335 |
| bitpack | 0.98539 | 0.98955 | 1.00295 | 1.00248 |
| cfg_dfa | 0.99142 | 0.99132 | 0.98339 | 0.98680 |
| chacha20 | 1.10521 | 1.11072 | 1.11046 | 1.11325 |
| ecs_soa | 1.08496 | 1.08432 | 1.07509 | 1.08008 |
| expr_vm | 0.89982 | 0.89924 | 0.93621 | 0.92993 |
| fannkuch | 0.94481 | 0.95245 | 0.96372 | 0.97018 |
| graph_dijkstra | 0.91687 | 0.92245 | 0.92216 | 0.92805 |
| hash | 1.03254 | 1.05140 | 1.02178 | 1.05993 |
| interp | 1.02980 | 1.02881 | 1.03565 | 1.03402 |
| json_scan | 0.94651 | 0.93917 | 0.93795 | 0.93335 |
| knucleotide | 0.99517 | 1.00064 | 1.06046 | 1.04605 |
| lz | 1.08866 | 1.09811 | 1.09234 | 1.09262 |
| mandelbrot | 1.01492 | 1.01867 | 1.01967 | 1.01969 |
| matmul | 0.98642 | 0.98593 | 0.98702 | 0.98576 |
| nbody | 1.01978 | 1.01300 | 1.01758 | 1.44676 |
| nqueens | 0.88783 | 0.88898 | 0.86141 | 0.86248 |
| ray_bvh | 1.04865 | 1.05624 | 1.04486 | 1.05102 |
| regpressure | 1.06196 | 1.06385 | 1.05433 | 1.05111 |
| rel_tree_walk | 0.69097 | 0.68270 | 0.70489 | 0.70212 |
| sha256 | 1.10488 | 1.05734 | 1.15120 | 1.12365 |
| simd_scan | 0.35025 | 0.35277 | 0.34933 | 0.35099 |
| slice_simd_saxpy | 1.00032 | 1.00005 | 0.99776 | 0.99741 |
| sort | 1.02338 | 1.02715 | 1.01889 | 1.02684 |
| spectral | 1.01018 | 1.00967 | 1.00790 | 1.01151 |
| sroa_alias | 1.08966 | 1.08871 | 1.09081 | 1.09219 |
| threaded_vm | 0.88106 | 0.88294 | 0.88194 | 0.88163 |
| trees | 0.68449 | 0.69320 | 0.65772 | 0.69046 |
| words | 1.06781 | 1.07015 | 1.07045 | 1.07226 |
| Geometric mean | 0.94976 | 0.93717 | 0.95267 | 0.95168 |
| Wins | 15 | 15 | 14 | 15 |
| Trimmed geometric mean | 1.00513 | 0.99233 | 1.00931 | 1.00944 |
| Over 5% behind | 8 | 10 | 9 | 11 |

Replacing each loss with a tie gives a primary mean of 0.92540.
Reaching 0.90 requires gains beyond closing those gaps.

Sum the sizes of text symbols with `nm -S` to exclude page padding.
The other 18 files match f96d2fb0 byte for byte. The SSA pass at 031f9ab8 changed no benchmark binary.

| Program | f96d2fb0 | c5943db3 | 04462dda | 5125bffd | 61d0d2d8 |
|---|---:|---:|---:|---:|---:|
| bigint_mul | 7824 | 7753 | 7753 | 7753 | 7753 |
| bitpack | 7869 | 7869 | 7869 | 7720 | 7720 |
| ecs_soa | 8523 | 8280 | 8280 | 8280 | 8280 |
| graph_dijkstra | 8304 | 8304 | 8233 | 8233 | 8233 |
| hash | 5629 | 5629 | 5603 | 5603 | 5603 |
| json_scan | 11162 | 11162 | 11146 | 11146 | 11146 |
| mandelbrot | 5260 | 5206 | 5206 | 5206 | 5206 |
| matmul | 6496 | 6482 | 6482 | 6482 | 6482 |
| nbody | 8417 | 8240 | 8208 | 8208 | 8208 |
| ray_bvh | 8571 | 8426 | 8426 | 8426 | 8312 |
| rel_tree_walk | 6888 | 6839 | 6839 | 6839 | 6839 |
| slice_simd_saxpy | 10705 | 10705 | 10705 | 10705 | 10705 |
| spectral | 9092 | 9048 | 9016 | 9016 | 9016 |
| words | 7165 | 7165 | 7165 | 7024 | 7024 |

All 43 Linux steps passed. The release bootstrap matched the independently built compiler.
Fuzz seeds 129700 through 131699 exposed one failure, seed 131549.
The checker accepted an invalid constant slice and passed an untyped call to lowering.
Both f96d2fb0 and 61d0d2d8 failed at one and 16 threads.
At cb7a8465 the original and reduced inputs report E7082 in both modes at both thread counts.

## Integrated optimizer at c77d8163

Use the release compiler with SHA-256 `bbf01c5ed7c798a8416cc0d766fcfb152894e4ed139e9099924ea65a3eadee7c`.
The 32 benchmark sources match 749b764b. Twenty executables differ from f96d2fb0.
Nine differ from 61d0d2d8. Across all 32 programs, the sum of text symbol sizes
increased from 280,242 to 287,216 bytes since 61d0d2d8.

| Program | 61d0d2d8 bytes | c77d8163 bytes |
|---|---:|---:|
| bitfield_packet | 5938 | 5929 |
| chacha20 | 6689 | 6608 |
| interp | 6685 | 8005 |
| nbody | 8208 | 11072 |
| regpressure | 8894 | 8540 |
| sha256 | 8483 | 8447 |
| slice_simd_saxpy | 10705 | 12438 |
| sroa_alias | 6873 | 8105 |
| words | 7024 | 7329 |

Each row below compares the changed executable with the previous version on CPU 15.
Use baseline amd64, alternate execution order and move the stack in 16-byte steps with ASLR off.
The column for cycles gives the median of paired ratios. Check byte identity after integration
before carrying a result over from an isolated branch.

| Change | Program | Pairs | Cycles | Instructions | Cycle wins |
|---|---|---:|---:|---:|---:|
| Periodic grouping | sroa_alias | 15 | −11.53% | −13.36% | 14 |
| Bounded vector count and integer coloring | words | 15 | −16.61% | −8.92% | 15 |
| Register hint | bitfield_packet | 23 | −0.74% | −2.61% | 17 |
| Loop rotation | regpressure | 13 | −4.47% | −22.39% | 13 |
| Loop rotation | sha256 | 13 | −0.49% | −0.28% | 12 |
| Specialization and loop trace | nbody | 13 | −6.01% | −21.92% | 13 |
| Specialization and loop trace | slice_simd_saxpy | 13 | +0.09% | −0.11% | 5 |
| Packed recurrences | chacha20 | 13 | −6.68% | −44.87% | 13 |
| Dispatch copies | interp | 15 | −10.15% | −5.99% | 15 |

The recurrence pass saves far more instructions than cycles. SSE2 needs two shifts and
a bitwise OR per packed rotation. It also needs lane permutations between groups.
The 13 pairs used 29.04% fewer instructions than Clang 18 at -O2 but 3.51% more cycles.
For `slice_simd_saxpy`, the larger function showed no measurable benefit.

### Failed throughput experiments

Under concurrent load, 80 pairs after 60 warm-up pairs gave 288.65 ms for f96d2fb0
and 283.95 ms for cb7a8465 on the same 251,218 lines. The candidate won 39 pairs.
Its paired median was 0.10 ms slower. Its last 24 builds took 277.55 ms at the median.
None met the million-line floor. Keep this series separate from the final measurement.

A pass 4 cache reused 1,601 syntax copies for 824 KB. The first and second waves
still deferred 429 and 378 procedures for polymorphic calls. The serial join replayed
624 bodies and built 1,373 instances. Eight no-cache pairs at 16 threads reduced
instructions by 0.19% but raised the median from 242.05 to 245.20 ms on eabe52b1.
Preparing syntax on workers cannot eliminate serial type binding and instance checking.

The source loader saved 6.1 ms with two threads but only 0.8 and 0 ms in two series
with 16 threads. Batch merging of worker patches saved 1.2 ms between the worker join
and the end of image generation with two threads. Neither result closes the throughput gap.

### Four Clang references

Use the protocol for f96d2fb0 on CPU 15. All 1,600 executions matched the reference outputs.
The SHA-256 of `gstage13-cycles.txt` is `d6eb02b012a75f565fa49dd6a3ed4441c6b67e5990aca98f5c5d63f2fb276559`.

| Program | 18 -O2 | 18 -O3 | 21 -O2 | 21 -O3 |
|---|---:|---:|---:|---:|
| aosoa_particles | 1.01583 | 0.64712 | 1.00512 | 0.65015 |
| bfs | 0.96879 | 0.96212 | 0.97036 | 0.96190 |
| bigint_mul | 0.92652 | 0.92680 | 0.92498 | 0.92494 |
| bitfield_packet | 1.05539 | 1.05571 | 1.05585 | 1.05743 |
| bitpack | 0.98067 | 0.98433 | 0.99604 | 0.99769 |
| cfg_dfa | 0.99319 | 0.99204 | 0.98441 | 0.98429 |
| chacha20 | 1.03179 | 1.03459 | 1.03756 | 1.03457 |
| ecs_soa | 1.08476 | 1.08631 | 1.08435 | 1.08494 |
| expr_vm | 0.90305 | 0.90470 | 0.93550 | 0.93571 |
| fannkuch | 0.94979 | 0.94966 | 0.97186 | 0.96985 |
| graph_dijkstra | 0.90339 | 0.90085 | 0.90954 | 0.91373 |
| hash | 1.02920 | 1.04791 | 1.03492 | 1.04172 |
| interp | 0.92960 | 0.92962 | 0.92846 | 0.92865 |
| json_scan | 0.94593 | 0.93494 | 0.94209 | 0.93095 |
| knucleotide | 1.00732 | 1.00776 | 1.07280 | 1.06971 |
| lz | 1.08761 | 1.08968 | 1.08459 | 1.08790 |
| mandelbrot | 1.01239 | 1.01761 | 1.01946 | 1.02021 |
| matmul | 0.98642 | 0.98641 | 0.98689 | 0.98608 |
| nbody | 0.94051 | 0.93899 | 0.94132 | 1.33874 |
| nqueens | 0.89046 | 0.88992 | 0.86418 | 0.86285 |
| ray_bvh | 1.04911 | 1.05125 | 1.04108 | 1.03927 |
| regpressure | 1.01176 | 1.01174 | 1.00036 | 0.99966 |
| rel_tree_walk | 0.70448 | 0.70065 | 0.70630 | 0.70065 |
| sha256 | 1.09678 | 1.05259 | 1.14782 | 1.11653 |
| simd_scan | 0.34038 | 0.34000 | 0.33995 | 0.33923 |
| slice_simd_saxpy | 0.99797 | 0.99795 | 0.99809 | 0.99944 |
| sort | 1.02308 | 1.02620 | 1.02326 | 1.02758 |
| spectral | 1.01090 | 1.01207 | 1.01167 | 1.01219 |
| sroa_alias | 0.96100 | 0.96148 | 0.95844 | 0.96114 |
| threaded_vm | 0.88325 | 0.88430 | 0.88393 | 0.88402 |
| trees | 0.68197 | 0.69169 | 0.65482 | 0.68785 |
| words | 0.89075 | 0.89220 | 0.89002 | 0.89176 |
| Geometric mean | 0.93061 | 0.91721 | 0.93326 | 0.93106 |
| Wins | 19 | 20 | 19 | 20 |
| Trimmed geometric mean | 0.98323 | 0.97002 | 0.98766 | 0.98631 |
| Over 5% behind | 4 | 5 | 5 | 6 |

Against Clang 18 at -O2, the ten individual stack positions gave geometric means
from 0.92065 to 0.94460 and 18 to 22 wins. Removing each position's best three
gave means from 0.97166 to 0.99903. No position reached 0.90 or 24 wins.

Replacing the four losses above 5% with ties gives 0.92159. Replacing all losses
with ties gives 0.91618. If only those four programs improve, their cycle counts
must fall by 23.48% in geometric mean to reach 0.90. Even four wins leave one win missing.

| Program | Formula M cycles | Clang M cycles | Instruction ratio | Cycle wins out of 10 |
|---|---:|---:|---:|---:|
| bitfield_packet | 114.21 | 108.25 | 0.99736 | 0 |
| ecs_soa | 247.66 | 228.91 | 1.25680 | 0 |
| lz | 747.03 | 688.68 | 1.37227 | 0 |
| sha256 | 1163.23 | 1060.27 | 1.06060 | 1 |

The following observations come from the measured binaries. They identify work to remove,
but do not assign a cycle cost to individual instructions.

- In `bitfield_packet`, the processing loop reloads and stores the accumulator on the stack.
  The low field is extracted again after the insertion chain. Reading it earlier extended live ranges
  and spilled the loop counter. The register hint removed three copies but did not remove the dependency.
- In `ecs_soa`, Formula reloads a column base from the frame and materializes floating constants inside the loop.
  An indirect neighbor can refer to an earlier write. Disjoint column ranges alone cannot justify reordering iterations.
- In `lz`, the prefix comparison takes 11 instructions per matching byte at 0x4014e9.
  Clang takes six at 0x1480. Formula forms two addresses with separate additions.
  The scalar exit at the first mismatch does not prove a full vector is readable.
- In `sha256`, the round has 52 instructions at 0x401410 versus 48 at 0x1480 in Clang.
  Formula rebuilds a table base and moves eight state values before the back edge.
  Folding word loads into additions saved instructions but increased cycles by 3.85% in the isolated trial.

### No-cache throughput

Compare f96d2fb0 and c77d8163 on the same 252,770 driver lines. Build the million-line
single file with `--emit obj`. Alternate the order. Pin single-thread builds to CPU 4.
For 16-thread driver builds, discard 60 warm-up pairs before measuring 80 pairs.
Compare every output byte with the corresponding single-thread reference.
The candidate reproduced its own release binary.
The SHA-256 of `driver-formula-release-16.jsonl` is `43b5ff75efc7b29d54f5439caff9f1adc329391a4a814ae00f480eba0541c749`.

| Input | Mode | Threads | Pairs | f96d2fb0 ms | c77d8163 ms | Lines/s | Wins |
|---|---|---:|---:|---:|---:|---:|---:|
| driver | debug | 1 | 7 | 717.80 | 717.20 | 352,440 | 5 |
| driver | debug | 16 | 80 | 195.60 | 193.00 | 1,309,689 | 59 |
| driver | release | 1 | 7 | 1246.90 | 1240.70 | 203,732 | 5 |
| driver | release | 16 | 80 | 262.30 | 260.40 | 970,699 | 58 |
| corpus | debug | 1 | 7 | 970.90 | 965.50 | 1,035,733 | 6 |
| corpus | debug | 16 | 7 | 297.00 | 296.40 | 3,373,819 | 4 |
| corpus | release | 1 | 7 | 1095.90 | 1077.70 | 927,902 | 6 |
| corpus | release | 16 | 7 | 311.20 | 314.90 | 3,175,611 | 2 |

The paired median difference for 16-thread release builds was −1.75 ms.
The last 24 builds took 260.85 ms at the median. The best build took 248.90 ms.
At 1.2 million lines/s, the budget is 210.64 ms. The median must fall by 49.76 ms (19.11%).
Only 24 of 80 builds met the 252.77 ms floor. The 76th fastest took 273.30 ms.
To reach 95%, that build time must fall by 20.53 ms.

Median phase times were 17.9 ms to load, 91.2 ms to check and 150.4 ms to generate code.
These independent medians do not sum to the median build time. Even removing all loading
cannot close the gap. If only generation changes, it must lose about a third of its time.

Nine separate traces of `measure` put 59.61 ms in procedure checking and 15.81 ms in declarations.
Generation took 137.25 ms at the median. It spent 7.80 ms before the first procedure,
110.82 ms in the worker interval and 18.96 ms after the last procedure.
The sum of procedure durations divided by the worker interval was 15.89 on 16 threads.
Perfectly balancing those 6,959 procedures at the same total cost saves less than 1 ms.
Reducing work per procedure and moving serial checks off the critical path are separate requirements.

### Cost of the compiler stages

Build the driver from 2b2fda1a with each compiler, one thread on CPU 6, release, cache disabled.
Rotate order and reverse direction over 11 rounds. The last two rows use a separate series
with 2d5de8d5 as the common reference. Report median counters and output file sizes.
The last column compares paired cycles with the preceding stage within each series.
Some rows group changes. Small differences include scheduling and frequency variation.

| Through revision | M instructions | M cycles | Output bytes | Median ms | Paired cycle change |
|---|---:|---:|---:|---:|---:|
| f96d2fb0 | 10788.64 | 6005.53 | 9442208 | 1292.2 | Reference |
| c5943db3 | 10804.48 | 5964.41 | 9438112 | 1279.9 | -0.094% |
| 04462dda | 10821.33 | 5972.20 | 9438112 | 1258.8 | 0.177% |
| 5125bffd | 10866.65 | 6016.06 | 9417632 | 1281.6 | 0.884% |
| 031f9ab8 | 10654.09 | 5976.47 | 9417632 | 1252.0 | -0.670% |
| 61d0d2d8 | 10639.81 | 6010.14 | 9417632 | 1300.0 | 0.727% |
| cb7a8465 | 10640.05 | 5951.14 | 9417632 | 1234.4 | -0.321% |
| fecabfe1 | 10645.90 | 5969.11 | 9417632 | 1254.2 | 0.319% |
| 0f21d806 | 10676.79 | 5973.74 | 9413536 | 1255.3 | 0.006% |
| 59e6ab14 | 10676.79 | 5989.39 | 9413536 | 1269.9 | 0.300% |
| 2d5de8d5 | 10684.02 | 5968.83 | 9413536 | 1281.0 | -0.104% |
| 3869a613 | 10688.24 | 5976.08 | 9413536 | 1250.8 | 0.131% |
| c77d8163 | 10691.42 | 5971.41 | 9413536 | 1237.5 | 0.110% |

### Seed 133509

All 43 Linux steps passed at c77d8163. The next 2,000 seeds, starting at 131700,
found one wrong result on baseline amd64, v3 and v4. This blocks integration.
Both the original and the reduced case first fail between 57067b02 and 3ee1937b.
The original gives `f6f267e9bbdcf8c8` in debug and at compile time but `c9ab6ffebe61e389` in release.
The published 749b764b gives the first result in all three modes.

For the reduced case, truncate 1858323565 to 19 signed bits and 0x1905CDD4E064F320 to 14 unsigned bits.
Starting at 0xCBF29CE484222325, mix 246893, 13088, six zeros, 1727553890, three zeros, 1727553890 and two zeros.
For each value, XOR, multiply by 0x100000001B3 modulo 2^64 and XOR with the product shifted right by 29.
Independent integer evaluation gives `5cb14f487092d381`. The faulty release gives `ac816ca037de0d29`.

### Correction and qualification at 38e9795b

The left shift kept 17 instead of 45 when a new constant moved the operand columns.
Reuse the right shift count. Create other new constants before indexing their destination columns.
The regression test fills the columns to capacity. All three inputs matched in debug, at compile time,
and in release on baseline amd64, v3 and v4 with one and 16 threads.

All 43 Linux steps passed. The zero-C release fixed point matched the independent compiler:
`83f853656b90766edfdea9f272b5d38bf4d8a9a75d451ffa1891993fa4847fbe`.
Seeds 131700 through 133699 produced no findings. All 32 measured programs matched c77d8163 byte for byte.
The four Clang comparisons therefore apply to the corrected executables.

Repeat the no-cache protocol with f96d2fb0 on the same 252,774 lines.
The release log for 16 threads has SHA-256 `1303c8cad94b267d253659591331a31628a032d9bfc756793925b3c9d2955b76`.

| Input | Mode | Threads | Pairs | f96d2fb0 ms | 38e9795b ms | Lines/s | Wins |
|---|---|---:|---:|---:|---:|---:|---:|
| driver | debug | 1 | 7 | 686.00 | 678.60 | 372,493 | 6 |
| driver | debug | 16 | 80 | 195.15 | 192.90 | 1,310,389 | 64 |
| driver | release | 1 | 7 | 1776.30 | 1769.60 | 142,842 | 6 |
| driver | release | 16 | 80 | 263.15 | 260.90 | 968,854 | 58 |
| corpus | debug | 1 | 7 | 967.80 | 959.10 | 1,042,644 | 7 |
| corpus | debug | 16 | 7 | 297.30 | 297.80 | 3,357,958 | 4 |
| corpus | release | 1 | 7 | 1097.80 | 1080.80 | 925,241 | 4 |
| corpus | release | 16 | 7 | 313.90 | 310.60 | 3,219,575 | 4 |

At 16 threads, the paired median release difference was −1.85 ms. The last 24 builds took 262.65 ms at the median.
Only 20 of 80 met the million-line floor. The fastest build took 247.4 ms against a budget of 210.65 ms.
Loading, checking and generation took 17.9, 91.7 and 150.85 ms at the median.
The single-thread release time increased for both compilers. Compare only within the same series.

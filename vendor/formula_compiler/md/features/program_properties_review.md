# Challenges to the eight proposals

The first two reviews give design counterexamples. The repository trials below record implementation results.
Numbers refer to the [proposals](program_properties.md).
The first review attacks the initial design. The second attacks its replacement.

## Integration results at 242958bb

The [cached reader](../../../tests/data/replacements/preview/main.fm) calls a blocking procedure through a local alias.
The unmodified helper reports `.Offline` and `.Short`. The nonblocking caller selects the cached reader and reports `.Missing` and `.Short`.
The terminal and JSON traces name the same source procedures. The compiler checks the contract against the selected body.
The blocking query still reports incomplete coverage of implicit calls.

Change the empty-cache result from `.Missing` to `.Short` in a second checkout.
With `diff --errors preview.cached_word`, both graphs identify the selection in `cached_word` and the indirect dependency in `main`.
The inferred failure set shrinks to `.Short` without changing the public signature.

The final release IR of `tests/slice_bounds_guards.fm` keeps zero checks for `guarded_range`, one without the length sign proof,
and two when a branch bypasses the offset guard. The original compiler kept two in each procedure.

The arena fixture produced 43 byte-identical JSON diagnostics before and after the release-site filter.
Neither compiler reported A2012 on any of the 13 Linux application roots with the rule enabled.
The filter preserved all 52 Linux and Windows objects for the applications and their project tools.
Inspecteur `894018a` with Trame `335092d0` observes the published theme serial instead of the deleted busy flag.
Its two process reader fixtures run on workers. All 71 headless tests passed without toolkit warnings.

## First review: where the original guarantee fails

1. **Effects.** A procedure calls a function pointer under `push_context`. A graph of direct calls misses the target.
   The context graph can omit even direct calls there. An empty set then certifies an actual file read.
   Separate unknown calls from known effects. Do not select the first witness by worker completion order.
2. **Queries.** LPF skips a generator that creates the only blocking call. A hover based on the partial graph says the opposite of a build.
   An editor can also retain an ID after the workspace reuses its storage. Version the result and expose missing evidence.
3. **Contracts.** A callback bypasses checks emitted only at direct call sites. In `offset + 16 <= len(data)`, addition can wrap.
   A proof about a mutable slice descriptor can also survive its replacement. Enforce at entry and tie facts to values.
4. **Services.** Two hidden provider scopes call the same generic through a stored procedure pointer.
   Which scope wins when the pointer escapes? Specializing every combination also multiplies machine code.
   Try an explicit typed argument and ordinary specialization before adding a binding construct.
5. **Test reuse.** Two tests share a counter. Skipping the first changes the second even with identical code and no host calls.
   A test can also observe addresses or scheduler order. A set of named services cannot certify determinism.
   Change the unit of reuse and demand positive evidence of isolation.
6. **Arenas.** `arena_reset(&arena, mark)` preserves earlier allocations. Invalidating every view rejects correct parsers.
   Reusing the same address after reset does not revive an old slice. Model nested marks and allocation history.
7. **Errors.** A handler catches one failing call and a second call returns the same variant.
   Subtracting the variant from a procedure-wide set hides it. Compute what escapes at each exit before taking the union.
8. **Diff.** Two identical wrappers change names in one revision. A hash cannot decide their lineage.
   An unchanged call can bind to a different overload. Compare checked bindings and distinguish evidence from guesses.

## Second review: what still breaks after the rewrite

1. **Effects — hold the new restriction.** A bounds failure calls the current handler. The handler logs to disk.
   No source call in the frame names that handler. A strict claim about all execution must include implicit runtime edges.
   Test the default and replaced handlers, deferred calls and foreign entry. Report an unresolved hook as unknown.
   A source-only explanation can ship first if it labels its scope. It cannot certify absence.
2. **Queries — try positive evidence.** Change an imported helper without touching the open buffer.
   A document revision alone admits the stale path. Bind replies to the whole workspace generation, including overlays.
   Cancel a pending query during a workspace rebuild. Its reply must never point into the next snapshot.
3. **Lengths — try existing guards first.** A helper writes a byte to an output stream before its first index.
   Adding an entry guard changes observable behavior on short input. Never infer a new precondition from the first access.
   Compare traces on short input. If existing guards suffice, reject new syntax for this use case.
4. **Services — challenge the local example.** Binding a reader to one procedure does not exercise transitive replacement.
   Test `run_application → save_draft → save_note` with both host services replaced. See [scoped substitution](program_properties.md#4-scoped-static-replacement).
   A saved callback can outlive the borrowed clock. Reject its escape. Test nested bindings, early return and deferred cleanup.
   Compare two states of one provider and an unrelated binding. Neither must duplicate a clock-only body.
   Keep the scripted deadline test for read order. It cannot evaluate transitive replacement.
5. **Test reuse — no hits yet.** The same arithmetic test can observe a different rounding mode or target instruction set.
   Start with integer-only operations and a controlled runner. Include the harness, not only the test body, in the proof.
   If a closed image is cheaper to run than to certify, abandon this cache. Never use an impact report as a substitute.
6. **Arenas — limit the diagnostic.** An arena has two pointers. The second resets to an earlier mark after the first stores a view.
   A mutable alias also invalidates the apparent ordering of marks. Forget unsupported state, including stale inner marks.
   Require a separate proof for growing arenas. A missed warning cannot justify treating a load as valid.
7. **Errors — keep the result advisory.** A deferred action writes a named result after the return expression.
   Widen an exposed or cleanup-modified result. Unresolved returns must still include success as a possibility.
   Absence of listed errors never proves termination or justifies removing the call itself.
8. **Diff — require coverage labels.** An unchanged generator reads a different `#load` input.
   The restricted checker can see identical source on both sides. Show unknown generated behavior, not an empty change set.
   Distinguish an unavailable root from a deleted one. Do not silently run either revision to fill missing information.

## Follow-up review of transitive service binding

The local clock experiment checked read order only. It gave no evidence for or against substitution through an unchanged caller.
These cases record the review of the earlier service prototype. The current design uses static procedure replacement.

| Counterexample | Required outcome |
|---|---|
| An alias imports `clock`; another module also exports `now` | Substitute only the resolved marked operation of `clock`. |
| A pointer to `run_application` exists before the binding | Resolve it under the current selection or reject the call. Never call the host by accident. |
| Two tests use `fixed` with distinct local states | Share code, keep separate read counts. Swapping test order must not change either count. |
| A clock logs through the selected filesystem | Include the filesystem in this instance key. Without logging, share the clock-only instance. |
| A file provider timestamps writes through that logging clock | Reject the provider cycle with both operation names. Ordinary recursive helpers remain valid. |
| A helper shadows a clock, registers cleanup and returns early | The inner cleanup observes the inner clock. The outer cleanup observes the outer clock. |
| One root contains both a bound test and an unbound production entry | Keep the host reachable from production only. Check both call paths, not just the executable's symbol list. |
| A provider stores its state pointer in a global through a helper | Reject the escape or missing proof. A successful direct-call rewrite cannot establish lifetime safety. |

**Remaining risk.** The existing local resource checks do not prove arbitrary pointer non-escape.
Start with providers that access scalar fields directly. A forwarded state address needs a checked non-escape summary.
If that proof costs more than the call substitution saves, measure the explicit-provider baseline before extending the accepted subset.
The performance comparison must use identical read order, failure behavior and mutable state.

## Two ways to fool the performance experiment

- **Move work instead of removing it.** Collecting edges eagerly can slow every worker while a serial phase looks faster.
  Compare full builds with and without observers. Exercise retries and replaced bodies. Compare peak memory as well as elapsed time.
- **Change the program being timed.** A more restrictive input contract can remove observable error handling.
  Compare equivalent behavior first. Reject an apparent speedup that changes failure order or drops a cleanup.

## Integration review

The [implementation design](../infrastructure/program_properties.md) addresses these failures across features:

| Interaction | Failure to reproduce | Required result |
|---|---|---|
| Workspace and contracts | Replace a previously checked body with a blocking call during a modification wave | Same diagnostic as checking the final source directly, with no stale path |
| Query and lowering | Request a blocking path without an active contract | Evidence must not enable an entry trap or change the executable |
| Length and SSA | Four indexes reload one descriptor into four different IDs | Use the forwarded value in phase C. Never merge by spelling |
| Service and cache | Swap two implementations with identical signatures on a warm build | The selected target and observable state must change together |
| Test and runner | First checked program is destroyed before harness compilation | No dangling symbol or eligibility decision from the first check |
| Arena and ownership | A valid owner survives a mark reset | Only the invalid suffix view receives the diagnostic |
| Errors and cleanup | A deferred write changes the last result | No narrow promise or branch removal based on the earlier return |
| Diff and editor | A generated declaration is absent only under restricted execution | Report the policy gap, not a deletion or a complete negative result |

## Repository trials on the development branch

1. **Blocking.** In Build View, inserting `os.stat` into `receive_build` made `draw` fail with E5416.
   The Windows check also found an existing wait: signaling a futex acquired a bucket lock.
   The eight diagnostics described one cause. Native address waits removed the lock from the wake path.
   At `20a65aca`, annotating `draw` added 35,773 bytes across the same 4,887 text symbols in a release build.
   Do not remove guards based only on address use. A default argument exposed a missing edge.
   At `9581f00d`, only callers that omit the argument inherit the effect of its default. Synthetic adapters still need guards.
   A contextless callback still has no dynamic scope to check. A zero-timeout poll still inherits the general wait effect.
2. **Queries.** A positive path is useful only if it names the actual source call.
   A restricted check of the compiler reached an assertion over the generated Unicode width table.
   At `4a6566d8`, the checker reports incomplete coverage when it cannot verify that assertion.
   The UTF benchmark now prepares a short sample outside the timed loop instead of computing a type layout with `#run`.
   The checksum stayed at 1,137,276,230. The three inspection commands now accept `src/driver` and `tools/formulatool/src`.
   A false assertion still fails with E6058. An unavailable array length still stops the inspection with E6075.
3. **Lengths.** On 71 selected procedures, exact length guards removed 41 of 641 final element checks before consumer edits.
   The 7z method decoder went from 21 to zero. The ELF reader kept 13 slice checks.
   Lex now iterates over bytes without disabling bounds checks. Its three remaining checks protect slices, not each byte.
4. **Services.** Keep the clock on each `std:trace.Trace`. Production chooses a clock per object.
   A lexical override no longer applies when a stored callback runs. Passing the bound operation as a value now fails with E5608.
   The full span path also uses default arguments and a sink callback. None of the examined clock substitutions simplified a real test.
   Do not replace event-driven process tests with a clock override. It cannot deliver a process event.
5. **Test dependencies.** The first report marked all 2,240 test bodies with both unknown operations and unknown calls.
   At `c5bc8122`, the debug run of `tests/` counted 896 files, 646 images and 2,245 executed tests.
   The generated table contained 2,245 roots. The other 250 files had no runtime image.
   The report found file reads in 86 images and process operations in 106. These are reachable sites, not runtime traces.
   All 646 images had indirect calls. The depth limit of eight stopped at least one path in 600 images.
   Keep the dependency report for investigation. It cannot justify skipping an image.
6. **Arena views.** The fixed-buffer rule missed all three injected faults in copies of real code.
   Following typed allocations from growing arenas caught a read in `actions.fm` and a write in `common.fm`.
   It missed a view returned through `read_file_bytes` in `bench_cmd.fm`. A clean run cannot establish lifetime safety.
7. **Errors.** Twelve unchanged error returns in `std:net/address` became `or_return`.
   The five affected symbols grew from 6,540 to 7,207 bytes in a release object.
   Reusing zeroed fields for untouched named results reduced the total to 6,511 bytes.
   Two procedures still grew by 8 and 5 bytes. This is a size comparison, not an execution-time result.
   Keep explicit mappings such as invalid IP to invalid CIDR. Keep simple guards readable without a rewrite.
   On the original sources at `20a65aca`, the adjacent-guard experiment compared 148 of 166 candidate procedures.
   It recovered complete summaries for 40 of them. Of these, 38 had a smaller set of possible failures.
   In `std:strings`, the 15 candidates still reach indirect allocator calls. A clearer path does not close that gap.
8. **Diff and impact.** Field indices and declaration IDs share storage. Treating them alike invented a reference from
   `memory.tracking_bad_free` to `os.platform_file_read`. Checking the import and identity left `os.read` as the sole direct caller.
   On the CPU clock change in `std:os`, removing repeated transitive paths and spurious location changes cut 98,688 lines to nine.
   Use `impact` for the transitive paths. Fewer lines alone do not prove that all changes were found.

## Release self-build on workhorse

The 43 test steps passed at `b43f8e85`. The [speed gate](../infrastructure/speed_budget.md) did not pass.
The branch has 237,404 source lines. Its complete uncached release build must take at most 237.404 ms at the median.
The reference at `c4d9ae80` has 232,120 lines. Each series used 120 warm-up builds and 80 alternating triples on 16 threads.
Each build matched its reference binary. Other jobs ran during both series.

| Compiler and sources | Median, ms | Last 24, ms | Builds at the floor or faster |
|---|---:|---:|---:|
| Reference, first series | 321.40 | 305.35 | 3/80 |
| Branch on reference sources | 327.95 | 310.80 | 1/80 |
| Branch on its own sources | 353.45 | 321.70 | 0/80 |
| Reference, second series | 414.25 | 501.85 | 0/80 |
| Branch on reference sources | 540.95 | 537.00 | 0/80 |
| Branch on its own sources | 553.05 | 606.60 | 0/80 |

Neither series isolates the elapsed cost of the changes. Repeat on an idle host before release.
On the same reference sources, CPU 4 and one thread, the median user instruction count rose from 9,680,568,193 to 9,698,257,164 (+0.18%).
This comparison used six alternating pairs after two warm-up pairs. The runtime gain in the time parser does not demonstrate a compiler speedup.

### Removing repeated work

The 43 test steps also passed at `ca029cbc`. On its 237,441 lines, compare the release compilers from `45fd5e7c` and `ca029cbc`.
On CPU 3, six alternating pairs after two warm-up pairs gave these medians for an uncached one-thread release build:

| User counter | Before | After |
|---|---:|---:|
| Instructions | 10,127,008,109 | 9,944,513,537 |
| Branches | 1,591,701,330 | 1,560,868,378 |

Every binary matched. The 1.80% instruction reduction combines four changes:

- Compare offsets first when alias roots match. Remove the current load from the live mask without a variable shift.
- Test the current token kind before checking for contextual `or` or scanning for a newline before a postfix conditional.
- Read individual fields in analyzer walks and defer the parallel-loop scan until a scratch commit needs it.
- Select the IR compaction walk once per procedure and share the replacement traversal.

Expanding every `peek_kind` call saved work on unchanged inputs but increased the cost of compiling the parser itself.
Moving constant folding into a separate procedure added 1.4 million instructions. Reject both changes.
The 16-thread trial at `ca029cbc` took 366.35 ms at the median. The reference took 346.55 ms under concurrent load.
None of the 80 self-builds met the 237.441 ms limit. Fewer instructions do not establish the required elapsed time.

### Serial work and comparison at a2b485c5

The main-thread profile identified three more repeated walks. The loader now builds an output path only for the first import.
Descriptor collection reads node types before syntax. Demand checking filters references before reading candidate declarations.
All 43 test steps passed at `a2b485c5`.

On the same 237,500 lines at `a2b485c5`, the seven changes since `45fd5e7c` reduced median user instructions from
10,131,473,673 to 9,902,018,162 (2.26%). The CPU 3 protocol above produced identical binaries in every pair.

On workhorse, 120 warm-up builds preceded 80 alternating triples with 16 threads and no compiler cache.
Each build matched its reference binary. The host was 91% idle at the start. This does not establish isolation during the run.

| Compiler | Sources | Median, ms | Last 24, ms | Lines/s |
|---|---|---:|---:|---:|
| `c4d9ae80` | `c4d9ae80` | 259.80 | 269.55 | 893,457 |
| `a2b485c5` | `c4d9ae80` | 256.60 | 264.65 | 904,599 |
| `a2b485c5` | `a2b485c5` | 271.20 | 279.75 | 875,737 |

The branch took 3.2 ms less on unchanged inputs in this run. Its own self-build missed the 237.50 ms limit by 33.70 ms.
None of the 80 builds in any row reached the floor. The fastest branch self-build took 245 ms.
This revision missed the gate. Do not infer the cost of the new language features from the difference between the two self-builds.

### Waiting between compiler phases

The next trials changed scheduling and ownership. Each pair below used the same inputs.
Do not add the differences. Some work overlaps, and CPU time is not elapsed time.

- **Reachability.** The compiler ran 15 batches. In ten alternating pairs, keeping workers between batches cut median walk time from 11.55 to 8.90 ms.
  A default argument used to exclude the whole procedure from a batch. Process defaults before committing the body marks.
  If a default can mutate the program, discard the marks. In eight more pairs, the median fell from 8.95 to 6.39 ms.
  The number of committed worker results rose from 5,155 to 6,097. The output stayed identical.
- **Load.** Scheduling large files first reduced one paired median from 24.8 to 20.9 ms.
  Another run under load did not reproduce the gain. The extra file status calls are part of the cost.
  A 37-file input with two errors kept the same first diagnostic.
- **Checking.** A field shorthand forced a serial retry in 222 cases in the second wave.
  Workers now undo their edits before a retry. The instruction count for the 16-thread check fell by 1.57%.
- **Warnings.** Run the private procedure index alongside the other built-in rules. Publish its marks after the join.
  The candidate won 12 of 14 pairs under load. All 2,198 diagnostics in the comparison matched.
- **Static ELF.** Reserving space before the image removed a 7.7 MiB copy.
  The writer took 4.55 then 0.60 ms of main-thread CPU time in seven pairs.
  The median elapsed time from the last procedure to the end of generation changed from 20.0 to 19.6 ms in nine separate pairs.

### Release gate after scheduling changes

The 43 test steps passed at `de600be0`. The two commits through `ee89715a` changed only the intent.
The first 80 triples under concurrent load gave 274.55 ms for the branch self-build. Only 16 met the limit.
Repeat the full protocol on a quieter host instead of selecting individual fast runs.

On 2026-12-16 on workhorse, the next series started after 15 seconds with at least 88% CPU idle.
It recorded host CPU counters and process times throughout. Across groups of ten triples, median background load ranged from 1.33 to 1.43 CPU cores.
The release builds used 16 threads, `--cache never`, 120 warm-up builds and 80 alternating triples.
Every output matched its reference with `cmp`. Only the separate `measure` command supplied the line counts.

| Compiler | Sources | Lines | Median, ms | Last 24, ms | At floor or faster | Lines/s |
|---|---|---:|---:|---:|---:|---:|
| `c4d9ae80` | `c4d9ae80` | 232,120 | 238.80 | 239.60 | 11/80 | 972,027 |
| `de600be0` | `c4d9ae80` | 232,120 | 220.50 | 222.45 | 76/80 | 1,052,698 |
| `de600be0` | `de600be0` | 237,672 | 230.95 | 232.35 | 67/80 | 1,029,106 |

The self-build passed the [speed gate](../infrastructure/speed_budget.md) by 6.722 ms at the median.
On unchanged inputs, the candidate won 77 of 80 pairs. The median paired saving was 19.70 ms.
The difference between the two medians was 18.30 ms. The two statistics answer different questions.

## Decisions after the trials

- **Keep the length proofs.** They remove checks from existing code without new syntax.
- **Keep queries advisory.** A known path can explain a decision. A partial graph cannot prove a negative contract.
- **Keep the diagnostic local.** A2012 needs allocation provenance before it can follow a view returned by a helper.
- **Use static replacements for synchronous calls.** The Trame trial below kept the public signatures.
  Use an explicit owner for callbacks that outlive the scope.
- **Do not cache test results.** The current reports identify dependencies but never establish a closed execution.

## Consumer challenges for the next implementation

### Select a replacement where the choice lives

Trame at `095a775f` supplies the deciding case. In `src/config/config.fm`, `save_user` reaches
`fsx.write_atomic` through `write_user_file` with flushing enabled. The Unix implementation calls
`write_over`, then `replace`. A failed rename leaves the previous preferences in place.
A failed directory sync after a successful rename leaves the new preferences visible. Both return false.
Replacing the whole save operation hides the distinction.

Inject failures at the rename and directory sync boundaries. Check the return value, file contents,
operation order and cleanup in both cases. Compare an explicit provider with static selection across the call chain.
Count changed signatures, indirect calls and specialized bodies. Require two states of one provider type to
produce separate logs without duplicating code. Keep the test that exercises the real file system.

For delayed work, the owner selects the service. Two LPF servers can have different clocks.
A suite worker runs after submission under a fresh context. A borrowed binding cannot follow that worker
past the end of its scope. Compare a clock stored in the owner with a timestamp argument at each decision.
Use the timestamp when it preserves the number and order of reads. Do not copy borrowed state into the ambient context.

### Separate test compilation from test execution

An image hash computed after emission cannot save compilation. Measure the two checks, emission and execution
separately on `tests/stdlib_utf8.fm`. Compare a targeted run with the same file in a directory run.
Treat the harness executable as a possible reusable artifact. Run it again for each invocation.
Changing `FORMULA_TEST_FILTER` can change which tests run without changing any executable byte.
Keep qualification builds independent: `--list-walks` must exercise its own compiler path.

Nine alternating runs per file used an optimized compiler with one thread pinned to one core.
Both checks include loading. Emission includes the file write. Execution includes process startup and output collection.
Each column gives a separate median in milliseconds.

| Test file | Mode | First check | Harness check | Emission | Execution | Total |
|---|---|---:|---:|---:|---:|---:|
| `stdlib_utf8.fm` | debug | 26.5 | 19.9 | 8.2 | 10.0 | 66.2 |
| `stdlib_utf8.fm` | release | 26.9 | 19.9 | 21.9 | 7.9 | 78.1 |
| `stdlib_crypto_rsa_sign.fm` | debug | 26.5 | 19.6 | 9.8 | 473.2 | 530.4 |
| `stdlib_crypto_rsa_sign.fm` | release | 26.4 | 19.3 | 24.5 | 245.3 | 316.9 |

With both checks retained, a free cache hit saves at most 21% on UTF-8 and 4% on RSA across both modes.
Avoiding the harness check as well raises those estimates to 48% and 9%. These are estimates, not measured cache gains.
First test whether one invocation can share checked declarations without hiding diagnostics or changing compile-time execution.

The [single-check trial](../infrastructure/tests_as_code.md#why-the-harness-has-a-separate-check) used a debug compiler for nine pairs on one thread.
UTF-8 fell from 77.3 to 51.9 ms in debug and from 94.9 to 65.2 ms in release.
Reject that implementation. The harness missed an imported warning that the build policy turns into error A0001.

The [exact syntax trial](../infrastructure/tests_as_code.md#why-the-harness-has-a-separate-check) retains both checks.
It reuses the parse when the harness reads the same bytes. It still reports the imported A0001 error.

Eleven alternating pairs used an optimized compiler pinned to one core with one worker. Every test ran in both variants.
The table gives median paired differences in compiler CPU time. It excludes CPU time in the test executable.

| Test file | Debug saved | Release saved |
|---|---:|---:|
| `stdlib_utf8.fm` | 3.3 ms | −0.3 ms |
| `stdlib_crypto_rsa_sign.fm` | 6.2 ms | −3.7 ms |

Keep the syntax reuse for the measured debug gains. Release differences varied across runs.

### First implementation review at 8345ed28

The full suite passed 40 of 43 steps. Two failures came from the same runtime check:
`standard_contracts.fm` stopped in `page_allocator_proc` under both ordinary and list walks.
The CLI test still expected the entire chain on each line of `impact`. The updated test checks one predecessor per line.
The separate Linux Build View check found three E5418 diagnostics on paths to the system clock.

- **Callbacks.** Test the same operation through a direct call, a copied procedure, a closure and a field imported with `using`.
  A contextless procedure converted to a contextual procedure value can lose its entry check.
- **LPF.** Compare definition locations before and after completion with an unsaved import.
  Close the import while a reply waits for space. The old reply must not describe a discarded buffer.
- **Slices.** Release IR for ELF `parse_header` went from 13 slice checks to zero. Git pack `read` went from 15 to 13.
  Four ELF readers still had two checks each after a range helper.
- **Services.** Explicit callbacks in Trame changed five signatures on Unix and nine declarations across platforms.
  The two failure cases passed with 53 config tests and 30 file system tests. Static selection preserved the signatures.
  It first rejected the provider's independent file read. After that fix, it rejected the default caller location on `save_user`.
- **Test reports.** A nested assertion has effects even when it returns a scalar.
  An absent source initializer does not establish zero storage: the image writer fills the type descriptor table.
- **Arenas.** The checker now finds the injected read after reset through `read_file_bytes`.
  A fixed array length needs no evaluation. Reading an indirectly addressed slice length does.
- **Errors.** A switch that lists every named member can still fall through for an unnamed enum value.
  An inner loop exit does not prove that the outer loop returns.
- **Impact.** A target resolved from a local copy differs from its syntactic binding. That difference alone does not identify a default argument.

### Second implementation review

- **Effects.** Direct page allocation on Linux removed an opaque call edge. It still allocates.
  Keep the primitive effect separate from the dispatch mechanism. Test a real page round trip under `@(nonblocking)`.
  A local boxed as `any` can share storage. Its initializer no longer proves the target of later calls.
- **Queries.** A full response ring separates computing a result from publishing it.
  Check the request and its source revisions again before publishing. The path used to identify a buffer
  and the path used to resolve its relative imports can differ.
- **Slices.** A successful `data[:2]` has length two even if the original length is unknown.
  The optimizer must still check that the original slice contains two elements.
- **Services.** The isolated Trame trial at `eb777901` kept the public signatures.
  The rename failure left the old profile visible. The directory sync failure left the new profile visible.
  Both paths reported failure and removed temporary files. This distinction needs the real file operations between the two injection points.
  The trial alone did not exercise a provider that returns from a nonreturning operation or a hidden state name that matches a public parameter.
- **Tests.** On a generated case with 22,000 statements and a 4 MiB environment key, a fixed detail buffer reduced median peak memory
  from 61,372 to 56,508 KiB over five debug runs. Both medians were 0.11 s.
  A small report does not imply a small graph. Charge target resolution and argument matching to the same budget.
- **Arenas.** Keep facts about empty paths before the first mark. After a successful acquisition, skip a repeated failure branch.
  A reset can invalidate the bytes behind a view even if the procedure returns a copy of the view.
- **Errors.** A discriminant can wrap to zero in its storage type. Interpret a return using its stored value before classifying it.
  Compare the coverage of both summaries independently of the declaration graph.
- **Impact.** Nested expansions need the outer invocation site. Multiple additions and removals at that site do not identify pairs.
  Report the two sets separately unless one old and one new target remain.

### Integration cases for the third cycle

The second suite at `ff35a0cc` built 194 of 199 Modus modules in each mode. All five failures used the same
contextless comparator in `trust_store`. A generic comparator constrained by `where #run` built the five modules
but stopped inspection of the driver with E6107. Reject that design: inspection must work without executing project code.
The guide's driver and IP parser queries now run in `tests/explain_cli.fm`.

The last graph review found 11 direct and three transitive references to `qr.encode` in Trame.
One and 16 threads produced identical JSON. A self-comparison produced no change events, with incomplete coverage.
The 16 KiB test report showed four of 11 changelog tests and six of 21 archive tests. All tests ran in both cases.
These results support targeted dependency inspection. They do not establish that a previous test result is reusable.
With `FORMULA_TEST_FILTER`, the report showed row 11 of 11 and row 21 of 21 respectively. Each run executed one test.

The final service review checked the two directions of the nonreturning contract and the hidden state name.
Trame at `14124d13` also returned `EINTR` from the first directory sync. The real retry loop called the provider
again. The second call synced the actual directory and the save succeeded. The two permanent failures still returned false.

The follow-up at Trame `27322dd0` removed the four adapter modules. The save test binds
two ordinary procedures inside a value block. A direct call from the replacement reaches
the original directory sync. Trame `0e929124` also handles error results explicitly.
The 53 configuration tests and 30 filesystem tests passed in debug and release.

### Tool migrations with the integrated compiler

Formula at `7c85b79b` built these local tool revisions. Select the migrated Trame checkout
with the `trame` and `vendor` collections. The repositories still pin their published inputs.

| Original Trame | Local Trame | Local project revisions |
|---|---|---|
| `521c41e5` | `905be5cd1` | Ardoise `6ec934245`, Inspecteur `6df7fd2ba`, Socle `72c6dd2f4` |
| `a630c0d4` | `7d093a0c1` | Atelier `c6dd7bf16`, Cliché `8b628da34`, Classeur `6ec2de0cd`, Feuille `fbd9e6918`, Galerie `28360b3ea` |
| `a630c0d4` | `7d093a0c1` | Papier `88993c764`, Plume `144a5fb2a`, Wren `985ff3d58`, Tower `f52c7347b` |
| Windows only | `7d093a0c1` | Ivoire `f08c99b2e` builds directly on Linux |

Run `migrate --rule E4193 --rule E5087 --check` on each tool root for both targets.
The second pass found no edits. Ardoise needed no source change.
Wren returns an integer exit code from `package_extras`. Test it against zero and return the actual code.
The migrator cannot infer that convention from an integer type.

All 13 project tools and both Trame tools linked on Linux and printed their command lists.
Ivoire reports usage with status 2. Windows coverage stops at object generation.
Trame's toolbox passed 91 and 92 tests respectively with Cargo and `FORMULA_ROOT` set.
Reading catalogue metadata through `trame:i18n` keeps the tool independent of widget construction.
These checks do not cover the graphical applications. In both original checkouts,
`ui.build_overlays` reaches blocking operations through font caches, task submission and native window calls.

### Trame frame checks after the tool migrations

Trame moved text preparation and desktop operations outside the nonblocking frame callbacks.
Both revisions kept the contracts on the main frame and `ui.build_overlays`.
The effect checks passed in debug and release on `18c522a1` (from `a630c0d4`) and `a4322b50` (from `521c41e5`).
Both revisions passed the project and catalogue checks.

The Formula checker previously lost sibling procedures when it specialized a local procedure.
With a matching file declaration, a callback returned 103 instead of 5 without a diagnostic.
At `b7ba6534`, all 43 steps passed in an isolated worktree in 3:08, including 924 test files and nine language files.
A separate Trame copy with `rich_run_of` local to `rich_layout_mode` built UI objects for Linux and Windows.
The Markdown renderer can use `lexer.tokenize_into` to avoid calling an allocator from its callback.

At Formula `aa270fa8`, set `TRAME_SOURCE` to Trame `18c522a1` and run `./build/formulatool modus-modules` in the Nix shell.
All 200 Modus modules, including the Trame desktop demo, compiled in both debug and release in 15.5 seconds.
The rebuilt compiler had SHA-256 `5c31bd8b7cfa69b2c5a651576c6a66a11ef972e2f3b8b8d398645ab93e1b6085`.

### Application checks with Formula aa270fa8

With Trame `18c522a1` and `a4322b50`, all 13 applications produced Linux and Windows objects.
All 13 linked on Linux. Wren linked its application object separately with `libwren_native.a`, `liblexbor.a`, Fontconfig, Opus and ALSA.
On both targets, the E4193 and E5087 migration checks proposed no changes in either Trame checkout's `src/ui`.

Nine applications reported 852 passing headless Linux tests.

| Application | Revision | Tests |
|---|---|---:|
| Classeur | `83d551743` | 257 |
| Plume | `98627fb2b` | 161 |
| Socle | `a6b19604a` | 23 |
| Inspecteur | `700298fa4` | 71 |
| Papier | `67d786ddf` | 42 |
| Atelier | `c6dd7bf16` | 40 |
| Cliché | `091cdfc3f` | 186 |
| Feuille | `f00d68828` | 33 |
| Galerie | `a5f05dd16` | 39 |

Galerie passed the same 39 tests with and without WebP. The total counts them once.
Ivoire `a423b0e1d` exited with status zero under `--test` without reporting a count.
The 1 MiB X11 INCR transfer passed on Xvfb with `TRAME_TEST_DISPLAY` set to the value of `DISPLAY`.
The thread detector also reported calls outside frame callbacks, including during startup and tests.

### Trame setup and Modus checks with Formula 6d5f7e93

Trame `655ba780` (from `a630c0d4`) and `a2df11ea` (from `521c41e5`) skip disk monitoring when the caller supplies the setup facts.
Both revisions passed the effect checks in debug and release.
On each revision, all 30 setup tests passed on Linux and the setup suite compiled to a Windows object.
Under headless Sway, each revision passed eight `process_start` tests, seven `process_tree` tests, one `subpixel_system` test and three `no_graphics` tests.

Only this review changed between Formula `aa270fa8` and `6d5f7e93`. The rebuilt compiler had the same SHA-256 digest.
With `TRAME_SOURCE` at `655ba780`, all 200 Modus modules compiled in both debug and release in 16.0 seconds.

### Font publication and annotation drawing

Under load, Inspecteur passed 70 of 71 tests. A font result arrived after the test's three setup frames and triggered another frame.
At `675f9723`, the test waits for font publication with a timeout before taking the sample.
It still requires exactly one frame after the sample. All 71 tests and 12 repeats of the affected test passed.

Tower exposed a lock in Trame's shared annotation drawing code.
Trame `66272f06` and `9e76778d` prepare annotation text before drawing.
Both revisions passed all 23 `mark_editor` tests and the effect and migration checks.
Formula `1d442517` retained the same compiler digest. With Trame `66272f06`, all 200 Modus modules compiled in both modes in 19.3 seconds.

On these two Trame revisions, the ten applications from the earlier run used the same revisions except for Inspecteur (`675f9723e`).
All ten applications and all 13 project tools produced Linux and Windows objects and linked on Linux.
The E4193 and E5087 migration checks proposed no changes in these 46 target builds.
All 852 headless tests passed, including 39 Galerie tests with JPEG and WebP. Ivoire again exited with status zero without a count.
The Trame toolbox passed 92 tests at `66272f06` and 91 at `9e76778d`.
Separately, Tower started under Xvfb and rendered three frames with 194 boxes.

Ardoise `9dbcafb` passed 63 headless tests with Rex and `TOOLKIT_BLOCKING_CHECK` on Trame `9e76778d`.
It linked on Linux and produced Windows objects for the application and tests.
This brought the total to 915 passing tests and 48 clean migration checks.

The Tower review found that the Windows event loop can wait for a rich clipboard copy outside the frame callbacks.
The frame contracts do not cover that wait.

### Windows clipboard contention under Wine

Trame `9ad8e20b` and `62cf57d0` serialize rich clipboard writes and paste requests on the Windows worker.
Both passed the debug and release effect checks, documentation checks and repository hygiene checks.
Both passed `tests/clipboard_station/contention_windows.fm` under Wine 11.21 on Xvfb.
Enable the test with `-D TRAME_CLIPBOARD_CONTENTION=true` and `FORMULA_TEST_FILTER=rich_copy_while_the_clipboard_is_busy`.

The test uses a hidden Win32 window on a private window station.
While the worker held the clipboard, `OpenClipboard` failed on the window thread.
The message pump returned before the worker released the clipboard. The test then verified the published text and HTML.
At `9ad8e20b`, 19 clipboard tests, six paste tests and two window station tests passed under Wine.
The eleven applications above produced Windows objects with the updated Trame revisions.
The E4193 and E5087 migration checks proposed no changes on that target.

On Windows 11 build 10.0.26300.9457, the first native run stopped before contention in SSH session 0.
With a null station name, `CreateWindowStationW` returned null and `GetLastError` returned 5 (`ERROR_ACCESS_DENIED`).
Trame `087fcf53` and `25713f62` changed only the tests and their intent.
The test now creates `TrameClipboard-<pid>-contention` with `CWF_CREATE_ONLY`, a private desktop and a hidden window.
Both revisions passed both station tests on native Windows and under Wine.
The isolated native contention test also passed on each revision.
The window thread could not open the clipboard while the worker held it. The message pump returned before release.
The test then read back `queued` and `<b>queued</b>`.

The shared build failed to overwrite `build/formula` with `IO_Error`.
The repeat used an isolated Git archive of Formula `932c1f8d` and a copy of the compiler with the same SHA-256 digest as `aa270fa8`.
With Trame `9ad8e20b`, all 200 Modus modules, including the desktop demo, compiled in debug and release in 15.4 seconds.

### Tower application checks

Tower `e66b37c81` passed all 934 headless Linux tests with `TOOLKIT_BLOCKING_CHECK=true`, an isolated profile and short XDG paths.
The application and tests produced Linux and Windows objects. Tower linked on Linux and rendered three frames under Xvfb.
The Windows link lacked the native archives.

The application total reached 1,849 passing tests, excluding Ivoire's uncounted run.
The 30 auxiliary tests (one for `update` and 29 for `towertool`) ran separately on Linux and under Wine.
The E4193 and E5087 migration checks covered 50 of the 52 tool and application targets.

### Wren and the migration checks

Wren `767d5a6a6` passed 325 browser tests and 34 host tests on headless Linux.
The isolated repeat of `nav_trust_end_to_end` also passed.
The application and tests produced Linux and Windows objects. The Linux executable linked and printed its version.

The 325 browser tests brought the application total to 2,174. This excludes the 34 host tests and Ivoire's uncounted run.
All 52 E4193 and E5087 migration checks passed: 13 tools and 13 applications on Linux and Windows.
Those checks did not cover Wren's separate `src/tools/e2e` suite, which reported 370 E5087 diagnostics at this revision.

At Wren `522e73f67`, the E5087 migration changed 920 lines across 51 files.
Trame `36787c04` and `606dc71f` each changed 12 lines in `tools/uia`. The edits only made discarded results explicit.
The E4193 and E5087 checks passed on the end-to-end test roots for Linux and Windows.
The full test suite compiled to objects for both targets. The Linux executable linked and passed `nav_trust_end_to_end`.
The `address_bar` filter triggered an assertion in `instant_now`. The full suite has no passing execution result at this revision.
With Trame `36787c04`, all 200 Modus modules, including the desktop demo, compiled in both debug and release.

GDB traced the assertion to `urlbar_index_ready`, which called `unix_ms_now` during `build_ui`.
At Wren `6f00e3015`, the full Linux test package rebuilt with `--test -D TOOLKIT_BLOCKING_CHECK=true`.
All six `address_bar` tests passed. The `chrome_` filter passed 19 tests. The browser suite again passed 325 tests.
The migration checks passed on Linux and Windows.
The `address_bar` run reported file operations while loading preferences (`main.fm:1979` and `main.fm:1981`) and selecting the download directory (`app_make.fm:107`).
Other reports involved the HTTP cache, crash handling, storage, `profile_file.fm:169` and fixture cleanup.
The run did not isolate which operations occurred during a frame.

At this revision, the callback checks `uv.open` before delivering suggestions.
The list can still be closed while it waits for its first index, so the callback can discard the first result.
Check the active request and its window instead. Reject stale replies after a query change or window closure.
Since `shell_actions_run` runs on the UI thread, test first-result delivery with a large history and check where the scan runs.

Separately, all six `testhost` tests passed on Linux. The Windows object compiled, but the direct link lacked the native symbol `wb_url_parse`.

### Wren history and first suggestions at 81788f69a

Both original `about:history` startup cases ran again. Starting at `about:blank` had hidden a crash.
During `build_ui`, `history_ui.fm` and `history_tree.fm` now read `app.frame_wall_ms` instead of calling `instant_now`.

The address field owns the request before the list opens. Each UI turn copies at most 128 entries.
A worker builds the index and searches it. Delivery checks the request version and tab before publishing at most 30 rows.
The large-history test started with 24,000 visits and added one after the first batch.
The revision change restarted the cursor at 128 instead of advancing to 256.
The index held 24,001 visits and found the new address. The first list showed eight sites.
The test rejected an earlier reply that was already ready and verified that closing the window prevented publication.
Continuous changes can delay capture. The test did not measure latency.

On headless Linux with `TOOLKIT_BLOCKING_CHECK=true`, all 325 browser tests and 24 profile tests passed.
The profile tests covered a visit saved while deletion was pending.
The filters `urlbar`, `address_bar` and `chrome_` passed 2, 6 and 19 tests respectively. These counts do not increase the application total.
System warnings outside callbacks remain. The Linux executable linked and printed its version. The Wren migration checks passed.
The application, browser tests, end-to-end tests and profile tests compiled to Windows objects. No native Windows run was reported.

### Wren file access at 6427839bd

GDB identified 22 call sites in the browser suite and 16 in the `address_bar` run at `81788f69a`.
Wren moved profile, cache and shutdown file access to workers. Startup and shutdown join their workers outside the active event loop.

With `TOOLKIT_BLOCKING_CHECK=true` on headless Linux, all 325 browser tests passed without Trame warnings.
The full end-to-end binary ran four filters: `address_bar` (6), `urlbar` (2), `chrome_` (19) and `nav_trust_end_to_end` (1).
Each filtered run passed without Trame warnings.
In `src/tools/e2e/urlbar.fm`, `urlbar_suggestions` compared `toolkit.blocking_count_here()` before startup and after `e2e.stop`.
The count on the test thread did not change. This covers calls that Trame instruments, not direct calls to `std:os` outside that instrumentation.

Three recovery checks used real processes with the status bar visible. The private profile was removed after `SIGTERM`.
Separate suites passed 34 host tests, 18 HTTP cache tests and 24 profile tests.
The application linked on Linux. The application and tests, including the end-to-end suite, compiled to Windows objects.
The migration checks passed.

### Windows application links and Wine runs

An isolated build linked three x86-64 PE32+ GUI executables with `lld-link` and the Windows SDK and CRT from xwin.
It used Trame `36787c04`, Plume `98627fb2b`, Tower `e66b37c81` and Wren `6427839bd`.
The compiler digest matched the one recorded for Formula `aa270fa8`.
Plume produced 32,785,920 bytes, Tower 59,381,248 bytes and Wren 118,633,472 bytes.
The build used Rust 1.99.1 with `cargo xwin --locked`, AVX2 for Tower's libwebp and SSE4.1 for Wren.
It used pinned Lexbor with shims and a copy of Ghostty without the duplicate `compiler_rt.obj` supplied by Rust.
These build adjustments were local to the experiment.

Under Wine on Xvfb, Plume and Tower returned status zero for `--version`.
Eight targeted Plume tests passed. Nine targeted Tower tests passed and one failed.
The Tower filter `markdown_artifact_link` passed two of three tests.
In `markdown_artifact_link_uses_the_authenticated_bundle`, `render.init_offscreen` returned false at `src/bench_test.fm:177`.
The original Tower trace did not identify the cause. In that run, only Plume reported `DXGI gives no factory`.
In a diagnostic Tower build, Wine failed to obtain a GL context and `CreateDXGIFactory2` returned `DXGI_ERROR_UNSUPPORTED` (`0x887a0004`).
After explicit configuration of Mesa 26.3.2 (EGL, DRI and Lavapipe), the instrumented test passed.
The original `tower-test.exe` then passed all three `markdown_artifact_link` tests under Xvfb.

Tower `21430149c` changed only the test and its intent. The application executable still came from `e66b37c81`.
With a fresh Wine prefix and no explicit Mesa settings, `bench_app` reported Trame's `DXGI gives no factory` and exited with status 1.
All three tests passed with the Mesa settings below. All three also passed on Linux.

The following settings worked together on a private 1280×1024×24 Xvfb display with Wine 11.21.
The run did not test which settings were necessary. Set `mesa` and `vulkan` to the Mesa 26.3.2 and Vulkan loader 1.4.363.0 package roots.

```sh
export __EGL_VENDOR_LIBRARY_FILENAMES="$mesa/share/glvnd/egl_vendor.d/50_mesa.json"
export LD_LIBRARY_PATH="$mesa/lib:$vulkan/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LIBGL_DRIVERS_PATH="$mesa/lib/dri" LIBGL_ALWAYS_SOFTWARE=1
export VK_DRIVER_FILES="$mesa/share/vulkan/icd.d/lvp_icd.x86_64.json"
export WINEDLLOVERRIDES="winedbg.exe=d;mscoree,mshtml=" WINEDEBUG=-all
FORMULA_TEST_FILTER=markdown_artifact_link wine tower-test.exe
```

Wren passed six testhost, 34 host, 24 profile and 18 HTTP cache tests.
Wine lacked `SensApi.dll`. Only a diagnostic build with `/delayload:SensApi.dll` ran Wren's `--version` and eight selected browser tests successfully.
The full browser run stopped at Wine's unimplemented `SystemTimeToTzSpecificLocalTimeEx`.
The initial headless configuration lacked a D3D12 device for graphical scenarios.
These runs do not establish native Windows behavior and do not increase the Linux test totals.

The first full Tower run under Wine passed 921 of 933 tests without the sources or WebP.
Plume stopped at `formula fmt` because `formula.exe` was missing.

### Targeted native Windows checks

The test VM ran Windows 11 build 10.0.26300.9457 with WARP 1.0.22 and Agility 1.620.2.
Tower passed all three `markdown_artifact_link` tests.
With a local `formula.exe`, Plume passed `a_file_opens_edits_saves_and_reopens` and `format_document`.
Wren passed 34 host, 24 profile, 18 HTTP cache and six testhost tests on Windows.

Wren `ea23c89e1` made one discarded result explicit in the Agility license list and 26 in the JavaScript image tool.
On Linux, `jsengine precompile -packed` produced identical bytes before and after the change.
The Windows JavaScript image measured 14,512 KiB.
The native Windows build produced the Wren application, browser tests and end-to-end tests with text, accessibility, `WREN_SHIPPED_CODE` and Agility enabled.
The application returned status zero for `--version`.

### Native Windows suites and idle frames

On the Windows 11 VM, Wren passed all 363 tests at both `ea23c89e1` and `7a1de9076`.
The second run reported no Trame warnings. Two Win32 recovery tests moved fixture work to a worker and exercised a rejected save and retry through the profile pool.
Plume `98627fb2b` passed all 154 tests. The log identified 12 instrumented call sites.
Tower `21430149c` passed 915 of 933 on its first run without WebP.

SSH session 0 did not allow swapchain creation. In the VM's graphical session, Wren used a hidden window.
The `chrome_` filter passed 20 tests, `urlbar` passed two and `nav_trust` passed one.
The separate `address_bar` run first passed five of six tests: four cursor blinks produced six frames.
Trame `b128c5c28` and `1b99bfa6` skip worker notifications when `themes_file_poll` finds the same file timestamp.
The native `address_bar` repeat passed all six tests.
On Linux, both Trame revisions passed 118 `prefs_page` tests, 28 `post` tests, debug and release effect checks and repository hygiene checks.

Tower `70324f0d` with Trame `3c98a172`, WebP and clipboard waits passed 926 of 933 native tests.
Twelve earlier failures disappeared and one new failure appeared. The seven failures passed in later targeted runs.
Server discovery had replaced the sidebar fixture's simulated transport with HTTP. The fixture now checks that it keeps its transport.
Tower `3fc8658d` passed 934 of 934 Linux tests with Trame `b33ee141`. The fixture logs still reported warnings.
The same revisions passed all 933 native Windows 11 tests with WebP and `TOOLKIT_BLOCKING_CHECK=true`.
DirectWrite changed the measured zoom width from 98.208 to 118.8 pixels.
The dialog now accounts for pending measurements and the previous bar's epoch. The idle check includes outstanding font jobs.
Trame `b33ee141` and `6ac26c5d` each passed 18 session tests on Linux and Windows.

Wren's final Windows filters passed: `address_bar` (6), `chrome_` (20), `urlbar` (2) and `nav_trust_end_to_end` (1).
Both the console and GUI executables passed three recovery scenarios with `--headless`:
two consecutive crashes, a crash after stabilization and a second instance during a live session.
The GUI executable's SHA-256 was `7c242dabfac87f564070af5f458dd27b495d40aedcc347abe983ee5a77ef5a0b`.

### Windows blocking warnings by source location

The initial Tower log (`geometry-final.err`) has 29 reports. Plume (`plume.err`) has 12.
Trame marks a thread when it builds an interface. It counts every guarded call on that thread but prints each location once per process.
The mark survives the frame. A test can inherit it from an earlier test on the same thread.
These logs identify sites, not call stacks, elapsed waits or the number of affected frames.

| Reported location | Tower | Plume |
| --- | ---: | ---: |
| Test source | 20 | 3 |
| Application source | 3 | 7 |
| Trame source | 6 | 2 |

**Tower.** The 20 test sites cover two image reads, eight download operations, three pin reads and seven swarm fixture operations.
The Windows image getter reports before checking for an offscreen clipboard (`clipboard_win32.fm:69–70`).
The six Trame sites cover directory inspection, temporary file cleanup, a store read and three configuration write steps.

The three application sites are `fsx.create_unique`, `fsx.writer_commit` and `fsx.delete_file` in `src/download.fm:452,462,463`.
The test calls `download_commit_unique` directly at `src/download_test.fm:831` and `:857`. It sets `wf.failed` at line 856 to exercise deletion.
The only application call is inside `download_run` at `src/download.fm:374`. Line 253 submits that procedure to the worker pool.

**Plume.** The test sites run Git, create a directory and read a target. Trame reports process startup and a store read.
Four application sites report LPF path resolution, loading, preparation and transition at procedure entry with `#location()`.
Two more delete staged files and backups in `lpf_action_disk_close`. The disk tests call the LPF procedures directly.
The editor resolves targets and prepares previews on the LPF worker. It submits transitions to `app.io` in `src/lpf_action_transaction.fm:50`.
The last site, `open_path_kind`, handles command-line paths before the loop. Dropped paths and session restoration use I/O jobs.
Tests also call `parse_place` directly.

**Remaining synchronous reads.** Both logs include `trame:store/store.fm:86`. Tower's `store.open_queued` queues writes but calls `open` for the initial read.
Plume calls `memory_open` before `host_open` in `src/app.fm`. The shared location does not identify which store triggered either report.
The suites passed with these reports. A clean interactive trace requires recording the caller and frame for each guarded call.

### Follow-up on the 41 Windows warnings

Tower `e119d8f` with Trame `6ac556a6` passed 934 of 934 Linux tests and 933 of 933 native Windows 11 tests.
Both runs enabled `TOOLKIT_BLOCKING_CHECK` and produced no toolkit warnings.
The first Windows build omitted `IMAGE_WEBP=true` and failed the image byte comparison.
With WebP enabled, the same test passed alone and in the full suite.
The Windows executable had SHA-256 `12a1978eff7682c0892878ef6fe58bfdd3b645b3561b9d9b261a4ad779830a2c`.

Plume `d13dab8` passed 154 of 154 native Windows tests after moving state loading before host startup and disk fixtures to workers.
Trame `e35ebbea` and `ad8648ee` each passed two busy clipboard tests and one offscreen test.
All six Windows logs had empty standard error. These runs cover the tested paths, not every interactive frame.

### Cost of the lexer boundary at aa270fa8

The uncached release self-build on workhorse used 16 threads and 244,316 lines.
The host did not sustain 88% idle for 15 seconds before the run.
After 20 warm-ups, none of 80 builds met the 244.316 ms limit.
The median was 279.40 ms (874,431 lines/s), with a median residual load of 1.27 CPUs.
Every image matched the single-thread reference.

On the same sources, alternate `c552790f` and `aa270fa8` for 50 pairs. Discard the first ten pairs.
Median times were 278.00 and 278.55 ms. The candidate won 20 pairs and took 0.10 ms longer at the median paired difference.
Four pairs on CPU 4 with one thread used 10.707 and 10.771 billion user instructions at the median. All images matched.

The checker took about 83 ms on `c696a9d2` and 124 ms on `d7122c2d` with the same compiler.
In an isolated experiment, removing only the `nonblocking` attribute from `tokenize_into` restored the lower cost.
The attribute activates a whole-program call graph walk. A single-thread check profile attributed 11.62% of sampled cycles to `effect_calls`.
Keep the contract. The target for optimization is the graph walk.

### Rejected effect frontier: a missed purity diagnostic

The first candidate limited call discovery to procedures reachable from nonblocking boundaries in a closed executable.
The release compiler shrank from 8,976,056 bytes (`aa270fa8`, SHA-256 prefix `5c31bd8b`) to 8,915,504 bytes (`e05acaf1`).
On the same 244,316 lines, discard six warm-up pairs and alternate 24 pairs with 16 threads and no cache.
The median fell from 280.95 to 237.35 ms. The candidate won all 24 pairs, saving 43.40 ms at the median paired difference.
The two compilers produced different images.

On its own 244,406 lines, the candidate took 234.15 ms at the median (1,043,801 lines/s), including 82.1 ms for checking.
After 20 warm-ups, 61 of 80 uncached release builds met the target. Times ranged from 229.0 to 293.1 ms.
The last 24 builds also had a median of 234.15 ms. Median residual load was 1.346 CPUs.
All 16-thread images matched the candidate's one-thread image. The suite passed 43 of 43 steps in 2:11.

Independent review found a missed `E5006` despite those passes. The wrapper below is outside the nonblocking call tree.
Its inferred blocking guard sets `uses_context`, which the later purity check reads.

```formula
#module program
@(nonblocking)
boundary :: proc() -> int { return 1 }
@(blocking)
leaf :: proc "contextless" #pure() -> int { return 0 }
wrapper :: proc #pure() -> int { return leaf() }
main :: proc() -> int { return boundary() + wrapper() }
```

The reference rejected `wrapper` at line 6, column 1. The candidate accepted both `check` and release executable builds for Linux and Windows.
Object builds still reported `E5006` on both targets. With a contextual leaf, the wrapper diagnostic moved from column 1 to 45.
Preserve the effects that other checks observe, including diagnostic locations. Exclude these timings from the accepted throughput result.

### Independent review of the corrected effect frontier

The corrected compiler (`e6b7ed30`, SHA-256 prefix) keeps the full graph when purity or code generation contracts can observe a guard.
Compare it with `aa270fa8` on the program above and seven separate variants. Keep the unrelated nonblocking boundary in each.

| Change from the example | Expected `E5006` declarations, in order |
| --- | --- |
| None | `wrapper` |
| Remove `"contextless"` from the leaf | `leaf`, `wrapper` |
| Insert a pure `inner` between the wrapper and the leaf | `inner`, `wrapper` |
| Remove the call to the wrapper from `main` | `wrapper` |
| Call `value()` in the wrapper, with `value :: proc #pure(n: int = leaf()) -> int { return n }` | `wrapper` |
| Bind `local := leaf` and call `local()` | `wrapper` |
| Replace the leaf call with `#insert("leaf()")` | `wrapper` |
| Give the wrapper a parameter `value: $Value`, return `leaf() + int(value)` and call `wrapper(0)` | `wrapper` |

For each source, run `check`, debug `build` and release `build` for Linux and Windows with one and 16 threads.
Disable the build cache. Compare exit status, error and warning counts, and all ordered JSON diagnostic events, including offsets and spans.
Both compilers rejected all 96 cases with 120 matching errors and no warnings. Every span starts at column 1 and covers the declaration name.

For a separate Linux amd64 release check, keep the same call graph but use void procedures without `#pure`.
Apply one contract at a time to `wrapper`. With `@(stack_bytes = 32)`, both compilers reported `E7003` on `wrapper -> trap_failed`.
The rejected compiler had accepted this program. With `#assert_vectorized(amd64)`, both reported `E7001` for the missing vectorized loop.
With `#explain`, the JSON explanation and executable matched the reference (image SHA-256 prefix `dedebd75`).
Without those contracts, the corrected compiler still produced the first candidate's image (`6f1f1aad`).
Both control images were 13,256 bytes long.

### Verified effect frontier at 1bc735c8

The corrected compiler passed all 43 steps in 2:04 with `nix develop --offline --command ./build/formulatool test`.
The integration at `435d0614` differs from the tested tree only in this review.
The release compiler's SHA-256 was `e6b7ed30a847d69ce3b4f3f41f45f29b44f3f49aca3cd42ffba04b037504fd83`.

On the same 244,316 lines from `aa270fa8`, alternate the reference and corrected compilers with 16 threads and no cache.
Discard six warm-up pairs. The corrected compiler won all 24 remaining pairs.
Median time fell from 275.70 to 233.60 ms. The median paired saving was 42.40 ms.
Each compiler matched its own one-thread output. The reference produced 8,976,056 bytes and the corrected compiler produced 8,898,232 bytes.

For the self-build, use the command under “Integrated self-build at c552790f” on the corrected compiler's 244,412 lines.
Workhorse met the initial 15-second idle condition. All 100 images matched the single-thread reference.
Discard 20 warm-ups. Median time was 233.25 ms (1,047,854 lines/s), including a median check time of 81.45 ms.
The last 24 builds had a median of 233.35 ms. The 80 samples ranged from 229.80 to 252.60 ms.
Of those 80, 71 met the 244.412 ms limit. Median residual load was 1.34 CPU equivalents.

An independent repeat on an isolated checkout of `435d0614` used the same release command without the initial idle condition.
All 100 images matched the one-thread build and the compiler itself (8,915,504 bytes).
After 20 warm-ups, the median was 233.50 ms (1,046,732 lines/s). The median check time was 81.70 ms.
Of 80 builds, 68 met the limit. Times ranged from 230.50 to 306.60 ms. The last 24 had a median of 232.90 ms.
With `TRAME_SOURCE` at `d736ad4a`, `./build/formulatool modus-modules` built all 200 modules in debug and release, including the desktop demo.

### Third-cycle measurement on workhorse

The 43 test steps passed at `ed86b619`. This includes 912 test files, nine language files and 199 Modus modules
in both build modes. Lex at `feb15ad` passed seven files. Trame passed 53 configuration and 30 file system tests in each mode.
The next commit, `9aa469fb`, changed only prose. A release build with one thread and list walks matched the 16-thread image.

E5419 prevents building the unmodified reference tree with the new compiler. Use two ordinary Formula adapters
in a separate checkout of `c4d9ae80` for the paired comparison. In `src/commands/measure.fm`, wrap the call to
`os.monotonic_nanoseconds`. In `library/devenv/editorconfig/resolver.fm`, wrap the call to `strings.compare`.
Keep both wrappers on their original lines. Both compilers use the same source and library in this checkout.
Each self-build still uses its own unmodified tree.

After 120 warm-up builds, alternate the order of these four cases and its reverse for 80 rounds.
Use 16 threads, release mode and `--cache never`. Compare each image with its own reference using `cmp`.

| Compiler | Sources | Lines | Median, ms | Last 24, ms | At floor or faster | Lines/s |
|---|---|---:|---:|---:|---:|---:|
| `c4d9ae80` | own | 232,120 | 234.25 | 236.95 | 33/80 | 990,907 |
| `c4d9ae80` | common | 232,120 | 235.35 | 238.00 | 37/80 | 986,276 |
| `9aa469fb` | common | 232,120 | 218.95 | 223.95 | 75/80 | 1,060,151 |
| `9aa469fb` | own | 242,599 | 239.90 | 241.85 | 56/80 | 1,011,251 |

On the common tree, the candidate won 77 of 80 pairs. The median paired saving was 16.00 ms.
On CPU 4 with one thread, alternate eight pairs and discard the first two pairs.
Median user instructions fell from 9,680,569,973 to 9,538,943,828 (1.46%).
The self-build passed by 2.699 ms at the median. It took 5.65 ms longer than the old compiler building its own tree.

### Final verification at df8f8ba7

The last review found a lost module sibling through a symbolic link and a shorter hover search after default matching.
Load the collection's siblings without changing the logical document path. Skip argument matching for signatures without default expressions.
Stop the error walk after a proven failing `or_return`. A status captured before a nonreturning cleanup remains in the bound.
The independent final reviews of contracts and arena and slice proofs stopped before a verdict.
Passing tests do not replace those reviews.

All 43 steps passed again, including 912 test files, nine language files and 199 Modus modules in both modes.
The optional Trame desktop demo was outside the module set. The separate Trame and Lex tests passed again.
The release image matched the single-thread list walk. Repeat the four-case protocol above on workhorse:

| Compiler | Sources | Lines | Median, ms | Last 24, ms | At floor or faster | Lines/s |
|---|---|---:|---:|---:|---:|---:|
| `c4d9ae80` | own | 232,120 | 235.35 | 235.60 | 23/80 | 986,276 |
| `c4d9ae80` | common | 232,120 | 235.30 | 235.15 | 19/80 | 986,485 |
| `df8f8ba7` | common | 232,120 | 219.45 | 219.75 | 74/80 | 1,057,735 |
| `df8f8ba7` | own | 242,707 | 240.30 | 240.60 | 63/80 | 1,010,017 |

The self-build passed by 2.407 ms at the median. The common-input comparison favored the candidate in 79 of 80 pairs.
The median paired saving was 16.25 ms. Median user instructions on CPU 4 fell from 9,680,569,911 to 9,539,071,502 (1.46%).

### Completed reviews at 40ae7ef9

The two interrupted reviews resumed independently. The contracts review caught two failures that the suite missed.
Build View rejected identical reports because two sort specializations had the same name.
Qualifying the comparator by its declaration fixed Compare in both headless Linux captures.
The Windows target now rejects the same page allocations as Linux under `#no_alloc` (nine E5415 diagnostics in the Windows fixture).
Cross-compilation does not exercise native Windows execution.

The arena review found a valid empty slice that triggered A2012 after reset.
Two direct reads of the same local in `data[i:i]` prove zero length. Distinct locals and volatile reads do not.
The slice review confirmed zero remaining checks in ELF `parse_header` and 13 in Git pack `read`.

The error query now shares a bounded proof that a direct call cannot return success.
On standalone WASM, `tcp_connect` returns `.Unsupported`. An unreachable continuation no longer adds `.Invalid_Address`.
The same continuation stays in the Linux result. Unknown calls retain the continuation. Cleanup can still prevent a captured return.

The test cache review reproduced a false pass after changing an import named `<helper.fm`.
The loader now identifies source inputs. A file name cannot classify a synthetic input.
The regression fails on the previous compiler. Generated directives exclude an image, and unreadable entries fail verification.
Changing the filter can turn a pass into a failure with the same executable.

On workhorse, pin `formula test tests/arithmetic.fm --threads 1 --mode MODE --cache POLICY` to CPU 4.
Use one cache directory. Alternate the order of `never`, `always`, `verify` and its reverse.
Discard two warm-ups per cell. These are medians of 11 runs in milliseconds, including all 16 tests.

| Mode | Never CPU / wall | Warm always CPU / wall | Verify CPU / wall |
|---|---:|---:|---:|
| Debug | 70 / 73 | 58 / 62 | 73 / 86 |
| Release | 77 / 79 | 51 / 52 | 81 / 83 |

All 43 steps passed in 2:48 (913 test files, nine language files, 199 Modus modules per mode).
The release image matched the single-thread list walk. Lex passed seven files. Trame passed 53 config and 30 fsx tests per mode.

### Self-build at 40ae7ef9

The first series missed the floor: 270.45 ms for 243,022 lines (898,584 lines/s, 10/80 at the floor or faster).
The reference on its own sources also slowed: 264.40 ms overall and 323.75 ms over the last 24 builds.
On common sources the candidate won 68/80 pairs. Median user instructions fell from 9,680,570,024 to 9,539,346,538 (1.46%).

Repeat the same four-case protocol. Sample busy CPU time from `/proc/stat` between builds.
Subtract the timed command's user and system time and divide by elapsed time.
The median residual per block of ten quadruplets ranged from 1.30 to 1.39 CPU equivalents.

| Compiler | Sources | Lines | Median, ms | Last 24, ms | At floor or faster | Lines/s |
|---|---|---:|---:|---:|---:|---:|
| `c4d9ae80` | own | 232,120 | 236.65 | 236.65 | 12/80 | 980,858 |
| `c4d9ae80` | common | 232,120 | 237.00 | 236.55 | 9/80 | 979,409 |
| `40ae7ef9` | common | 232,120 | 220.55 | 220.95 | 75/80 | 1,052,460 |
| `40ae7ef9` | own | 243,022 | 241.50 | 241.60 | 55/80 | 1,006,302 |

The candidate won 77/80 common-input pairs with a median paired saving of 16.25 ms.
The self-build cleared the floor by 1.522 ms at the median. Neither series establishes a per-build guarantee.

### IR and test runner follow-up at e066dba5

The release profile on workhorse put folding, dead-code removal and escape analysis among the largest individual costs.
Use `d899b015` as the input for both compilers. Pin one worker to CPU 4. Disable the build cache.
The IR walks and fold change through `aa9fb516` reduced median user instructions from 10,355,462,413 to 10,278,656,009 over four runs.
Each build matched the reference bytes. Reject two trials: counting listed values before compaction added 2.15 million instructions.
Expanding the replacement check at each read added 54.68 million. Neither change improved the work count.

The [choice proof](../infrastructure/program_properties.md) then removed six checks out of 1,126 across nine modules.
In four million JSON unescapes it saved 0.26% of user instructions. Cycles did not show a stable improvement.
This proof changes the generated image. Compare each compiler with its own single-thread output for determinism.

#### Test memory

Compare the baseline with its syntax cache disabled, the unmodified baseline, and the shared-cache change alone on that baseline.
Use release compilers with `--threads N test build/ast-profile/corpus --mode debug --cache never`.
Pin one worker to CPU 4 or 16 workers to CPUs 0–15. Use GNU time `%M` and `perf stat -e instructions:u`.
The table gives medians of three runs. Peak RSS does not sum simultaneous child processes.

| Syntax cache | 1 worker, MiB | 1 worker, billion instructions | 16 workers, MiB | 16 workers, billion instructions |
|---|---:|---:|---:|---:|
| Off | 90.7 | 39.92 | 250.8 | 40.01 |
| Per job | 132.6 | 33.69 | 370.3 | 33.70 |
| Shared, 24 MiB | 110.4 | 29.00 | 210.0 | 29.00 |

Sharing saves memory over the per-job cache at both worker counts. With one worker it still costs 19.7 MiB over no cache.
At 16 workers the shared variant also returns compilation pages before executing each harness.
All 63 verdicts and the bytes of all 27 cacheable executables matched across variants.

To reconstruct the corpus from `tests/` at `d899b015`, include `build_tags/`, `data/`, `fixtures/` and `imports/`.
Select top-level `.fm` files by these prefixes:

```text
context simd_ stdlib_memory stdlib_utf stdlib_sort stdlib_testing stdlib_json slice
warning_ polymorph union intrinsics defer error_assert error_map
```

Add these exact stems:

```text
arithmetic comparison_chain_growth division_checks error_config_default error_union_equality
explicit_file_windows inline_asm ir_rules_without_run regalloc_reordered_call_args release_loops
stdlib_strings testing_annotations
```

All 43 steps passed in 2:57, including 914 test files, nine language files and 199 Modus modules per mode.
An isolated combination with `1893ef8e` and `8cecac08` passed both fixed points, Build View Compare in both modes,
the Windows cross-build of Build View, seven Lex files and the 53 config and 30 fsx tests of Trame in both modes.

#### Contended self-build

The host did not sustain 88% idle CPU for 15 consecutive seconds in five minutes.
Run 40 warm-up triples and 80 timed triples without the idle gate. Reverse the order on alternate triples.
Use 16 workers, release mode and no cache. Compare each output with its reference using `cmp`.
The one-minute load average ranged from 28.06 to 59.36 on 16 hardware threads.

| Compiler | Sources | Median, ms | Last 24, ms |
|---|---|---:|---:|
| `d899b015` | `d899b015` | 1,140.85 | 870.45 |
| `e066dba5` | `d899b015` | 1,123.20 | 879.70 |
| `e066dba5` | own | 1,076.60 | 813.50 |

The candidate won 32 of 80 common-input pairs. The median paired difference was 36 ms slower.
The self-build reached 225,759 lines/s. No sample reached the floor. This run establishes no elapsed-time gain.

#### Repeat after the other suite finished

The same 80 triples ran with a one-minute load average between 9.49 and 12.77.
On the common sources, the reference took 268.95 ms and the candidate took 268.30 ms at the median.
The candidate won 51 pairs. The median paired saving was 3.90 ms.
Four alternating single-worker builds pinned to CPU 4 reduced median user instructions from 10,355,462,939 to 10,279,001,899 (0.74%).
Median cycles increased from 5.683 to 5.699 billion.

On its own 243,052 lines, `e066dba5` took 267.25 ms (909,456 lines/s). Four of 80 builds reached the floor.
A separate check combined that revision with `1893ef8e` and `52b12a5d` (tree `1e666bc6`).
Discard eight warm-ups. The 24 self-builds of 244,222 lines took 259.35 ms at the median (941,670 lines/s).
Six reached the floor. Every image matched its reference. The throughput target remains open.

#### Sparse alias groups and load forwarding

On the integrated tree `1e666bc6`, a one-worker release profile attributed 1.95% of sampled cycles to alias analysis
and 1.90% to forwarding inside a block. Search the opcode column for slots. Skip groups of eight flag bytes
that cannot mark a parameter or a column. Skip forwarding if the function has no scalar load.

Both compilers built the unchanged 244,222 lines with the cache disabled. Compare every image with the reference using `cmp`.
In six alternating pairs on CPU 4, median user instructions fell from 10,403,792,283 to 10,309,096,774 (0.91%).
Median user cycles increased from 5.876 to 6.028 billion. At 16 workers, discard 20 warm-up pairs.
The next 80 pairs took 408.20 and 395.75 ms at the median. The candidate won 43 pairs and saved 6.85 ms per pair at the median.
The last 24 medians were 361.25 and 359.65 ms. All outputs matched. Only the instruction reduction is established.

#### Integrated self-build at c552790f

On workhorse, the release compiler counted 244,241 lines in `src/driver`.
Build a reference with one worker. Run the following command 100 times and compare each image with the reference using `cmp`.

```sh
./build/formula build src/driver -q --threads 16 --release --cache never --format json -o build/gate-final
```

Discard 20 warm-ups. The 80 compiler-reported times ranged from 230.20 to 1,077 ms.
The median was 269.40 ms (906,611 lines/s). The last 24 builds had a median of 434.15 ms.
Only 17 of 80 builds met the 244.241 ms limit. All images matched the reference.
The median residual load was 3.94 CPU equivalents by the `/proc/stat` method above.
The median missed the target. This run does not isolate the effect of contention.

### Combined validation at 7c85b79b

The integration combines `2ba74222`, `master` at `1893ef8e` and the consumer changes through `dce4ceb1`.
Run `nix develop --offline --command ./build/formulatool test` from that revision.
All 43 steps passed in 4:17 on workhorse, including 922 test files, nine language files and the 16 determinism steps.
The site produced 167 modules. The patched Modus input built 199 modules in each mode.
The optional Trame desktop demo was outside this run. The suite does not measure the throughput target.

At `c552790f`, the Nix sandbox included Git for the init and vendor tests.
An independent `nix flake check` on a Git archive of that revision passed all 43 steps in 2:49.
Headless Build View captures reached Compare in both debug and release.

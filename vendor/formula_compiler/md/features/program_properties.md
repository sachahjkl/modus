# Checked program properties

Each section gives a source example or command and an expected result.
**Deferred** records an alternative. Diagnostics and command output are illustrative.
The [implementation reviews](program_properties_review.md) record counterexamples and open questions.
The [implementation design](../infrastructure/program_properties.md) gives the compiler integration, algorithms and limits for each numbered proposal.

Start with two independent experiments. Explain a known blocking path using existing contracts.
Then [test whether earlier proofs save work twice](#can-a-proof-pay-for-itself-twice) on existing source.
Neither requires new syntax, a persistent dependency graph or an ABI change.

## Shared limits

Distinguish a declared promise, a proven fact and missing evidence. A caller can rely on a promise only within its stated trust boundary.
A successful compilation does not certify external code. Missing evidence cannot justify removing a check, skipping a test or reporting no impact.

Share resolved identities, not a universal graph. Effects follow calls, impact also follows types and data, and lifetimes follow values through control flow.
Keep source locations relative to one checked snapshot. Do not retain compiler arenas for later queries.
Preserve existing behavior when no new contract or query requests information.

Use the [release self-build gate](../infrastructure/speed_budget.md) for each change and for the combined result.
Compare unchanged sources first. Measure an opted-in workload separately. Count graph edges, temporary bytes and generated instances where relevant.
Keep evidence paths, test fingerprints and comparisons off the normal build path. A new serial walk needs measured justification.

## 1. Inferred effects

**Decision: try one restriction, no closed list on every procedure.** A frame must never read a file, even through a nonblocking file API.
Blocking describes scheduling. File access describes the resource. One does not imply the other.

Start with a negative filesystem contract at an entry and trusted annotations at the host boundary.
Audit a small, closed group of primitives first. Treat foreign code, assembly, unclassified host intrinsics and unresolved callbacks as unknown.
For the new strict contract, reject both a forbidden effect and an unknown target. Distinguish the two diagnostics.
Preserve the [dynamic callback checks](dynamic_contracts.md) for today's contracts. They do not prove a new static restriction.

Reuse [effect propagation](effect_contracts.md) in `src/checker/effect_contracts.fm`. A context replacement cannot hide file access.
Follow resolved runtime calls, including expansions, default expressions evaluated at the caller, cleanup and selected generic bodies.
Keep compile-time execution separate. Include implicit calls such as the active bounds failure handler. Until coverage is complete, report source paths only.
Do not enable the strict contract on incomplete evidence.

Propagate new bits only. Recursion settles when no new bit arrives. Keep the existing source of active state as a boundary for that requirement alone.
Skip the new work when no observer needs it. Compare collecting edges during checking with the existing optional walk before changing either.

**Deciding case.** A frame calls a recursive helper under a replaced context. Only one branch reads a file.
Reject the frame and identify that branch. Replace the read with a path join and accept it. Replace it with an opaque callback and report missing evidence.

### Source and diagnostic

**Current Formula.** These three procedures belong to module `app` in `app/render.fm`.
The stub stands in for a trusted host declaration. The name `read_file` alone implies no effect.

```formula
@(blocking)
read_file :: proc() -> int { return 1 }

load_icon :: proc() -> int { return read_file() }
frame :: proc() -> int { return load_icon() }
```

Attach `@(filesystem)` to the primitive and `@(no_filesystem)` to the entry.
Keep the existing `@(blocking)` independent. Only the two declarations change:

```formula
@(blocking, filesystem)
read_file :: proc() -> int { return 1 }

@(no_filesystem)
frame :: proc() -> int { return load_icon() }
```

```text
error: frame forbids filesystem access
  frame → load_icon → read_file
  note: read_file declares filesystem access
```

For an opaque call, report `cannot prove that frame avoids filesystem access` at that call instead.
A helper needs no annotation. Combining `filesystem` and `no_filesystem` on one declaration is an error.
Check the selected bodies after replacement. Only a negative contract or an explicit query requests the strict graph.
Keep unknown edges separate from dynamic context checks. A failure hook can run user code through the current context.
Treat an unresolved hook as an unknown call, even when optimization can remove its guard.
Prefer a path to a declared operation over a path to an unknown call. Neither result implies blocking or allocation.

A helper that calls a procedure parameter leaves a requirement on that parameter.
Discharge it separately at each direct call, after replacement. For example, `relay(pure)` can pass while
`relay(file_read)` fails in another caller. Never infer a contract on `relay` from its observed callers.
Keep the ordinary edge to the helper: its other operations still count.
Share the argument walk with inspection, but require a closed, synchronous forwarding chain for verification.
Track visits with and without active state separately for each caller and parameter.
Use two bits per parameter in its caller's frame. The seed compiler cannot hash a padded record key field by field.
An escape, a write, a cycle, an unsupported argument or an exhausted work budget keeps an unknown edge.
An inferred callback edge has no argument frame of its own. If its target needs one, keep the gap.

**Earlier alternative, deferred.** `@(effects = {.Memory, .Graphics})` on `render_frame` was a closed allowlist.
Adding a new effect then changes the meaning of every old list. Try the single negative contract first.

## 2. Property queries

**Decision: explain one existing effect first.** A developer needs the reason a call blocks, not a list of all inferred flags.
For a selected checked procedure, return the property, its status, the source of the fact and one ordered path of call sites.
For example: `frame → load_icon → read_file`, with the blocking declaration at the end.
Show a declaration as a promise, a reachable operation as evidence, and incomplete coverage as unknown.

Use the same query for a command and [LPF](lpf.md). Resolve the selected overload and instance before traversal.
For a positive result, search on demand in breadth-first order. Break ties by module, path and source offset, then stable instance identity.
Visit each instance once. A truncated display must say that more steps exist. Never infer absence from a search limit.

The editor worker owns the snapshot. Include workspace generation, imported overlays, document revision, root, target, configuration and execution policy in the request identity.
Copy only the answer before retiring the snapshot. Discard a late answer after an edit.
Honor [LPF execution policy](lpf_execution.md): never execute a generator to complete a hover.
A known path remains useful even if another branch is unresolved. A negative answer needs complete coverage.

**Deciding case.** Give two paths equal length and reverse worker order. Require identical paths with one and sixteen threads.
Hide the only callee behind skipped generation. Expect unknown. Compare editor and command only under matching policies.

### Command and hover

Use the root, qualified procedure and property in that order. `app` names the source root here.
Use the unmodified example from section 1. Adding `@(nonblocking)` to `frame` instead makes this a contract violation.

```text
$ formula explain app app.frame blocking
app.frame: blocking (inferred)
  frame → load_icon → read_file
  read_file: blocking (declared)
```

Hover on `frame` shows `blocking · via load_icon → read_file`. The CLI preserves the locations of the two calls and the declaration.
For skipped generation, show `blocking: unknown (generated body unavailable)`. For complete negative evidence, show `blocking: absent`.
A known path with incomplete coverage still proves presence. Do not silently choose among overloads. List candidates if the name is ambiguous.
No new source syntax or LPF transport is required for the first hover.

## 3. Integer and slice contracts

**Decision: exploit existing guards first.** Only consider an explicit minimum length if a real cross-procedure case remains. A decoder needs 16 bytes.
The initial predicate is `len(data) >= 16`. It says nothing about alignment, initialization or the validity of a forged pointer.
Defer general refinement types, dependent products and arbitrary predicate calls.

Never infer an entry check from a later access. Earlier side effects must keep their order.
For an explicit contract, evaluate arguments once. Check the incoming descriptor at procedure entry, before user code, including indirect calls.
Use the normal failure path with the contract location. A failed precondition is a programming error.
A parser of external data must still return its ordinary truncation error before calling the decoder.
Limit the first version to ordinary Formula bodies. Do not change procedure type equality or foreign entry rules.

Use the same semantic check in debug, release and compile-time execution. Keep runtime checks unless the optimizer proves them redundant.
Do not make compilation success depend on optimization. A compile-time invocation that violates the condition fails during evaluation.
Attach the fact to the checked SSA value. A replacement descriptor needs a new proof.
Only use facts true on every incoming edge. Drop facts on uncertain mutation. Never infer non-wrapping addition from a wrapped comparison.

Feed the fact to the existing bounds pass in `src/ir/opt_loops.fm`. Do not clone a body to remove its entry check.
**Deciding case.** For a non-inlined decoder, keep one entry guard and remove repeated checks for indices 0 through 15 in release.
Exercise lengths 15 and 16 through direct and indirect calls. After replacing the slice, retain the check for index 15.

### Source and expected lowering

**Current Formula.** This is the first experiment. The branch must still return `false` for three bytes.
The input `01 02 03 04` must give `0x04030201, true`. Inspect the four index operations before inlining and after phase C.

```formula
decode_word :: proc(data: []u8) -> (u32, bool) {
	if len(data) < 4 do return 0, false
	return u32(data[0]) | (u32(data[1]) << 8) | (u32(data[2]) << 16) | (u32(data[3]) << 24), true
}
```

**Target, only if the existing guard cannot carry the fact across a call.** Place `requires` after the results and before the body.
The parameter names are in scope. `16` is a nonnegative integer constant. Evaluate this predicate once at entry.

```formula
decode_header :: proc(data: []u8) -> Header
	requires len(data) >= 16
{
	return Header {
		version = read(data[0:], u32le),
		flags   = read(data[4:], u32le),
		size    = read(data[8:], u64le),
	}
}
```

Here `Header` has two `u32le` fields and one `u64le` field. On a direct or indirect call with a short slice,
the proposed failure is `decode_header requires len(data) >= 16; got 15`. A fallible parser still checks first.
A literal short call in ordinary code must not become a release-only compilation error.

**Earlier alternatives, deferred.** Preserve these sketches as questions about the language, not syntax for the first experiment:

```formula
Port :: distinct u16 where value > 0
Percentage :: distinct int where 0 <= value <= 100
Positive :: distinct int where value > 0

pixel :: proc(image: Image, x, y: int) -> Color
	requires 0 <= x < image.width
	requires 0 <= y < image.height
{
	return image.pixels[y * image.width + x]
}
```

`set_opacity(120)` for a `Percentage` parameter was the intended rejection. Conversion and assignment rules remain open.
The `pixel` sketch needs chained comparisons, a storage invariant and overflow proofs. Neither axis bound alone proves the final index.

## 4. Scoped static replacement

A `replace` statement selects the implementation of a statically resolved call for the rest of its block and its transitive callees. It works in any runtime procedure.
In a block expression, the selection also applies to the final expression.

```formula
replace os.now = fake_now(&clock)
replace os.Filesystem = memory.Filesystem(&files)
```

The left side names an existing procedure or procedure group. The right side names an existing procedure or procedure group. No declaration needs a replacement attribute.

A procedure group pairs members by declaration name. Both groups must cover the same names without duplicates. Every pair must have matching parameter types, results and calling convention. If the binding supplies state, the replacement has one extra first parameter for that state. The state expression is evaluated once before the replacement takes effect.

An inner block can shadow any target. A duplicate target in the same block is an error. Deferred calls use the selection at registration. Context operations do not change the selection.

A direct call to the original procedure from its replacement reaches the original body. The original and its callees keep the other replacements, including the other group members. Ordinary recursive helpers retain their normal behavior. An indirect call or procedure value must not lose a replacement that can affect it.

An alias initialized directly from a procedure can follow the selection at each synchronous call.
Copying, capturing or returning the alias loses that guarantee. See the [cached reader](../../../tests/data/replacements/preview/main.fm).
The [forwarded reader](../../../tests/data/replacements/forwarded_preview/main.fm) passes the selected reader through a procedure parameter.
The checker verifies every use of that parameter before specializing the wrapper.
For delayed work, [store the state with the callback](../../../tests/deferred_replacement.fm). No lexical binding survives its block.

Select calls before checking transitive effects. A replacement that calls the real operation carries its effects. The compiler specializes bodies and passes state as ordinary arguments. It adds no runtime lookup, allocation or public ABI parameter.

### Local comparison: binding a procedure argument

**Current Formula.** This example verifies read order for one explicit argument. It cannot replace `clock.now()` inside `save_note`.

```formula
Clock :: struct {
	ticks: [3]int,
	next:  int,
}

scripted_now :: proc(clock: ^Clock) -> int {
	assert(clock.next < len(clock.ticks))
	tick := clock.ticks[clock.next]
	clock.next += 1
	return tick
}

expired :: proc(clock: ^Clock, now: proc(^Clock) -> int, deadline: int) -> bool {
	return now(clock) >= deadline
}

scripted_expired :: #bake_arguments(expired, now = scripted_now)

check_clock :: proc() {
	clock := Clock {ticks = {9, 10, 11}}
	assert(!scripted_expired(&clock, 10))
	assert(scripted_expired(&clock, 10))
	assert(clock.next == 2)
}
```

The first call returns `false`, the second `true`. A third read is a failure of this example even though the array permits it.
The bound procedure takes `(^Clock, int)` and returns `bool`. Check the read order as well as the results. Inspect release code separately for an indirect call.

## 5. Reuse of test results

**Decision: experiment with whole closed suites only.** A passing test is an observation about an execution.
A procedure cache hit proves neither isolation nor repeatability. Absence of named effects is insufficient.

Use one independently initialized test image as the candidate unit, including startup, ordered tests and teardown.
Never skip an individual test in shared state. Keep compilation, diagnostic expectations and IR assertions live.
Begin with a closed integer arithmetic fixture including its runner. Require known deterministic operations, fixed inputs and fresh private state.
Reject host observations, address-dependent results, shared mutable state, threads, unknown calls and uncontrolled initialization.
Until those conditions are enforceable, always execute. An opt-in annotation alone is not evidence.

For this experiment, hash the full pre-execution image and relocation description, runner and compiler identities, target features,
mode, selected tests in order, and all declared and observed inputs. Use exact keys as in [module caching](modules.md).
A missing input, unstable image or incomplete dependency list is a miss. Never publish failed, interrupted or partial runs.
A hit can save execution only. Compare the cost of producing the key with the time saved before adding storage.

**Deciding case.** Two tests increment one counter. Never reuse the first in isolation.
Change a loaded fixture without touching source. Require a miss. Run the same suite with reuse disabled as the reference.
Keep compiler qualification and determinism checks independent of reuse.

### Command and accounting

**Executable reuse.** With `--cache always`, the runner can restore the executable after both checks.
With `--cache verify`, it rebuilds and compares a stored image. By default both modes run the selected tests.
See [test inputs and exclusions](../infrastructure/tests_as_code.md#reusing-an-executable).

**Whole-suite experiment.** Run `formula test file.fm --reuse-results --cache always` on Linux amd64.
Write tests without parameters. Check results with `assert`. Each test can initialize and update several private integers.
Direct helpers in the same file can take integers and return an integer. The compiler checks every reachable body.
For example:

```formula
#module invoice
line_total :: proc(price, quantity: int) -> int { return price * quantity }
@(test)
invoice_total :: proc() {
	subtotal := line_total(125, 4)
	delivery := 75
	subtotal += line_total(50, 2)
	assert(subtotal + delivery == 675)
}
```

Imports, shared state, indirect memory access, recursion and unknown operations select the ordinary runner.
On a hit, the runner skips the complete process after both checks. A filter or `--explain-reuse` selects the ordinary runner.
Use `--cache never` for an uncached reference. Use `--cache verify` to compare the executable and force a replay.
The terminal shows executed and reused counts per mode. JSON gives `tests_executed`, `tests_reused`,
`proof_ns`, `key_ns` and `execution_ns`. An incomplete process has no confirmed count.

**Verdict report.** The report counts table rows separately from executed tests.
For example, the shift checks in `tests/arithmetic.fm` pass closed scalar values to `testing.expect_value`.
The divide checks remain outside the scalar subset because division can trap.

```text
$ formula test tests/arithmetic.fm --mode debug --explain-reuse
...
  image closure: unproved (native startup, implicit operations and relocated image outside proof)
...
  listed test row 4: t.test_shifts@tests/arithmetic.fm:37:1
...
    scalar proof: closed scalar operations; expectation boundaries=3
...
  tests listed: 16
  runner: executed=16 failed=0
```

The scalar proof covers the inputs to the expectations. It does not cover test state, output, termination or the whole image.
The flag must not read or publish saved results. Preserve the normal exit status on a failing test.

An executable hit counts as execution. The scalar proof never authorizes reuse of a test result.

## 6. Arena lifetimes

**Decision: begin with a local diagnostic, not a memory safety guarantee.** A parser keeps a header, marks its arena,
allocates scratch and resets to the mark. The header survives. A view of scratch does not.

Recognize resolved arena operations, not procedure names. Track direct local arenas, nested local marks and allocation sites in straight-line code.
Push a region at a mark. A reset to a known mark ends allocations since that mark, including nested regions.
New allocations after reset get fresh identities even when their addresses repeat. Invalidate deeper marks after resetting an outer mark. Destruction ends all regions.
Track fixed and growing arenas. A mark on a growing arena parameter gives a boundary for later allocations.
Carry origins through direct copies and subslices. A use after a known end cites the allocation, reset and use.
Check returns against deferred destruction before the value leaves the procedure.

For the first diagnostic, stop tracking a proof across an unresolved alias, escaping storage, unknown reset, loop or ambiguous join.
For a checked direct helper call, follow the returned view from an explicit arena pointer or allocator argument.
Treat failure separately from success. Reject unknown calls on a path that contributes to the proof.
Do not use missing evidence to optimize. Leave arbitrary pointer aliases and allocator callbacks outside the analysis.
Keep [resource ownership](resource_contracts.md) distinct: an owner can remain live while some of its views are dead.

**Deciding case.** Keep one view before a mark and one after it. Reset, allocate at the same address and read all three.
Only the old scratch view fails. Repeat with an outer reset and a copied subslice. Measure tracking cost on parser bodies.

### Source and diagnostic

**Current Formula, proposed diagnostic.** Import `std:memory`. Type-check this negative example without executing it.

```formula
read_scratch :: proc() -> u8 {
	storage: [64]u8
	arena := memory.arena_make(storage[:])
	header, ok := memory.arena_allocate_bytes(&arena, 8)
	assert(ok)
	mark := memory.arena_mark(&arena)
	scratch, allocated := memory.arena_allocate_bytes(&arena, 8)
	assert(allocated)
	view := scratch[1:]
	memory.arena_reset(&arena, mark)
	return header[0] + view[0]
}
```

```text
warning: view[0] uses storage released by arena_reset
  origin: scratch from arena_allocate_bytes
  borrow: view from scratch[1:]
  end: arena_reset(&arena, mark)
```

Replace the return with `return header[0]` for the passing case. A fresh allocation after the reset must not revive `view`.
Use the existing APIs. No lifetime parameter, ownership transfer or `@(unique)` on the slice is proposed.

## 7. Error sets

**Decision: infer escaping variants only for an enum declared with `@(error)`.**
The enum has a named zero for success. Ordinary enums do not encode failure, even when they have a named zero.
An error enum retains its normal enum layout and operations. A caller must handle, propagate or explicitly discard an error result.
Boolean statuses still propagate. Union assertions and other fallible operations keep their existing status semantics.
A boolean failure carries no enum variants. Different enum types never merge by spelling.

Compute a conservative upper bound for each exit. A literal contributes its variant. An unchanged `or_return` contributes the callee's failures.
A handler that returns a replacement contributes the replacement at that exit. A handler that continues contributes no return there.
Join exits by union. For a dynamic return, opaque callback or untracked mutation, use the whole eligible enum and mark the loss of precision.
Include deferred writes to named results. Treat success separately from the set of failures.
When no normal exit from a direct callee can return success, omit unreachable exits after its `or_return`. This proof does not require the callee to terminate.
Do not infer a narrow set from a body that was never checked.

For recursive groups, propagate growing sets to a fixed point. Bound memory by widening to the full enum when needed.
Expose possible errors in queries. The inferred set describes the checked body without changing the signature.

**Deciding case.** Map a read error to a configuration error at one call and propagate it unchanged at another.
Both must appear. Remove the second call and check that the original disappears. Repeat through recursion and an unknown callback.

### Source and query

**Current Formula.** Both procedures return the same enum. No inference changes the result type.

```formula
@(error)
Config_Error :: enum u8 { None, Denied, Invalid }

read_config :: proc(allowed: bool) -> (int, Config_Error) {
	if !allowed do return 0, .Denied
	return 1, .None
}

load_config :: proc(allowed: bool) -> (int, Config_Error) {
	value := read_config(allowed) or_return
	if value == 0 do return 0, .Invalid
	return value, .None
}
```

Use the same query as in section 2. A conservative summary does not require a witness for every variant.
In this example a path-insensitive analysis can include `.Invalid` even though `read_config` returns `1` on success.
If coverage is incomplete, JSON `variants` still gives the conservative bound.
The `known_variants` and `known_may_succeed` fields give the contributions found in checked exits.
The `may_return_unnamed` field includes unnamed enum values in the bound. If coverage is incomplete, `known_unnamed_failure` records a checked contribution.
These contributions do not prove that the program can reach an exit or that deferred cleanup lets the caller receive the captured status.
Use `formula diff old/root new/root --errors module.name` to see both summaries for a procedure in both roots.

```text
$ formula explain app app.load_config errors
app.load_config: Config_Error (possible failures)
  .Denied via read_config → or_return
  .Invalid via return
```

Offer migration only when checked propagation uses an ordinary enum as an error status.
A named zero alone does not distinguish an error enum from any other enum.
Share the diagnostic edit with the language provider and the CLI.
For E4193, require a named zero and a matching propagation destination.
The editor can edit only the current document. The CLI can edit a declaration in another file of the same owned module.
Require original, non-generated source for both the declaration and the propagation.
Recheck the edited program before the CLI writes files.

## 8. Semantic diff and impact

**Decision: compare checked roots on demand.** Show a reviewer's evidence for an edit. Do not use the report to skip tests.
Take two supplied source trees with explicit roots and matching target, options, dependency policy and compiler.
Expose configuration differences before comparing. Use the editor's non-executing policy by default and state where generation is missing.

Match by collection, module, declaration name and unambiguous overload identity. A file move within one module can preserve identity.
Compare signature, type layout, declared contracts, body and resolved references separately.
Compare inferred properties only when both sides support the same analysis. A changed binding matters even with identical source text.
An equal body fingerprint suggests a move or rename. It cannot establish identity. Keep ambiguous candidates as additions and removals.

Walk reverse references in both snapshots. Include calls, constant reads, type uses and generic instances where known.
Include calls from omitted defaults and checked expansions. Preserve visible procedure aliases as separate reference targets where the checker confirms them.
Separate missing inputs from deletions. A skipped generator can hide a changed `#load` input.
Show the predecessor of each affected declaration in a shortest path from the subject. Mark indirect calls, missing roots and skipped generation as gaps.
Sort results by stable source keys. Do not persist a graph for future invalidation.

**Deciding case.** Delete an overload so an unchanged caller selects another. Report the changed binding using both snapshots.
Move two identical wrappers at once and refuse a guessed pairing. Measure time and peak memory outside the build.

### Command, comparison and impact

Use two explicit root paths, old first. Both roots in this example declare module `app`.
Use the three procedures from section 1 for the new root. In the old root, replace only the body of `load_icon`:

```diff
-load_icon :: proc() -> int { return 1 }
+load_icon :: proc() -> int { return read_file() }
```

The diff example has complete coverage. For the impact example, add an unresolved generated declaration to the new root.

```text
$ formula diff before/app after/app
app.load_icon: body changed; blocking added
app.frame: blocking added via load_icon
public signatures: unchanged

$ formula impact after/app app.read_file
direct: app.load_icon
transitive: app.frame via app.load_icon
coverage: incomplete (generated body unavailable: app.generated_icons)
```

`impact` takes one root and a qualified declaration. List direct callers once. Exclude them from the transitive count.
If `app.generated_icons` is missing on either side of `diff`, show the same coverage warning and qualify the signature summary as partial.
The earlier `formula diff master` and bare `formula impact` sketches leave checkout selection implicit. Do not infer a Git revision or modify the working tree.

## Can a proof pay for itself twice?

**First experiment: remove work before it multiplies.** Try a decoder with an existing early return on short input.
Use the shape of `get_u32` in `library/bytes/endian.fm`, but use checked indexing in the experimental body.
Keep the current unchecked helper as a performance reference, not as the only baseline.
Try the same pattern in an actual compiler reader. Count eligible sites before adding a language feature.

`lower_bounds_check` in `src/ir/lower_expr.fm` emits one `.Bounds` instruction with a failure location.
`optimize_release` in `src/ir/opt_pipeline.fm` inlines before phase C calls `opt_bounds_eliminate`.
A late removal can improve machine code after the compiler has already copied and analyzed the check.
A fact at construction can avoid both costs. One check is not a whole control-flow block.

The [IR experiment](../infrastructure/program_properties.md#3-lengths-establish-the-proof-before-moving-it-earlier) found different length IDs before phase C.
First extend the existing dominating guard check after load forwarding. Use that result as a fourth comparison for the earlier experiment.
Compare the following three builds on identical checked source:

1. Keep the current pipeline.
2. Recognize a dominating minimum length but emit the same checks. Measure the cost of finding the fact.
3. Use that fact before emitting a constant index check. Measure how much downstream work disappears.

Start with an immutable descriptor, a constant nonnegative index and a single fallthrough after a rejecting guard.
Discard the fact outside that path. Never move a trap across a write, argument evaluation or cleanup.
Do not clear context requirements by counting deleted checks. Other checks and callbacks can still need the handler.
Count checks before inlining, copies, remaining checks, instructions selected and spills. Compare the hot loop and failure locations.
If phase C already removes every check, expect only a possible build gain. If no real sites qualify, stop.
If the smaller body now crosses an inlining threshold, check whether *more* copies erase the gain.

| Proposal | Work the compiler can avoid | Work the program can avoid | Reason to reject the optimization |
|---|---|---|---|
| 1. Effects | Record resolved calls once instead of rediscovering them in a second syntax walk | A separate proof of no memory writes can preserve a load across a call | More writes on the hot checking path; a callback can mutate memory without blocking |
| 2. Queries | Reconstruct paths only when asked | None expected | Retaining all snapshots costs more than a new query |
| 3. Lengths | Avoid creating checks and their inline copies | Drop comparisons still left after phase C | A duplicate entry check slows the common path |
| 4. Replacements | Share instances across states and irrelevant bindings | Direct calls can expose constants | Cloning and extra state arguments can outweigh dispatch savings |
| 5. Tests | Reuse syntax and optionally skip emission | None in the delivered program | Hashing and reading the image cost more than emission |
| 6. Arenas | Local diagnostics alone save no compiler work | No initial optimization | Two live views can overlap even when both lifetimes are valid |
| 7. Errors | Avoid constructing impossible branches only from a complete, stable proof | Remove an impossible failure branch without inlining | A widened set or a replaced body invalidates the proof |
| 8. Diff | No normal build work | None expected | Using an incomplete impact report for invalidation |

**Challenge the graph design.** Compare today's optional walk with emitting compact call records in worker-local storage during checking.
Publish records only for committed bodies. Discard retries, speculative `compiles` checks and superseded bodies.
Count the extra bytes written on programs with no observer. Compare diagnostics and resolved edges before removing any walk.
Keep separate transfer rules for context, effects and errors. A shared event is cheaper only if its consumers actually use it.

**Challenge purity.** `src/ir/opt_alias_loads.fm` already distinguishes pure calls.
A negative filesystem or allocation contract must never set `FLAG_CALL_PURE`.
A narrower experiment can ask whether a direct callee can write one particular location.
Require a proven memory summary covering aliases, nested calls and hidden state. Exclude atomic and volatile observations.
Preserving a load does not authorize deleting, duplicating or moving a trapping call. Compare a read-only helper with one write through an alias.

**Separate the measurements.** Compare compilers on one frozen source tree, then check each revision's own release fixed point.
Measure the generated reader in a separate run with identical input, observable output and both short and full records.
Use elapsed time and user instructions for both axes. Inspect code size and assembly, but never equate fewer instructions in a listing with faster execution.
The new compiler is itself a generated program. A faster self-build alone cannot tell which axis improved.
Report wins, losses and unresolved noise separately. A tool-only gain does not count toward the release gate.

# Everyday operations

The compiler owns lexical scope, control flow and proof obligations.
Libraries own policies, storage and algorithms. Prefer a typed call when it
can express the same guarantees. No implicit global cache or allocator.
Each item below includes the case that distinguishes it from a shortcut.

## Tables and change

1. **Search.** `find &p in players where p.id == id` returns the address
   of the first match or nil. Only borrow stable storage. Evaluate the
   source once, and stop evaluating predicates on success. Use a value and
   a presence flag for copied results. First, last, count, any, all, argmin
   and argmax share iteration rules. Empty all is true. Extrema keep the
   first tie. Test an empty input, an early exit and a write through a match.
2. **Simultaneous updates.** A group of `next` assignments followed by
   `commit` reads one old state. Stage all dependent results before the
   first write. Independent pointwise rows can stage scalars. Cross-row
   dependencies need explicit scratch space. Refuse overlapping destinations.
   Test a swap, a stencil, mismatched lengths and too little scratch.
3. **Keyed diff.** A sorted merge yields Added, Removed or Changed in key
   order. Keep borrowed rows, skip identical entries and reject duplicate
   or descending keys. Never allocate a full diff. Test changes at both
   ends, including empty inputs, and two different rows with one key.
4. **Inverse index.** Build from typed fields in `#run` and ordinary code.
   Keep row indices, not copies. Report both positions for duplicate keys.
   Dense bounded integer domains can use direct slots. Use sorted lookup
   for sparse domains or text. Do not size storage by a sparse maximum.
   Test missing keys, collisions, duplicate names and huge integer gaps.

## Lifetime and work

5. **Scoped resources.** `with file := open(path) or_return { ... }`
   reserves release after successful acquisition. Every exit runs it once.
   Reuse unique owners and declared release operations. A borrowed view
   cannot survive the owner through a return, stored alias or capture.
   Verify early exit, failed acquisition and a view copied into a local.
6. **Protocol states.** A consuming call invalidates the old unique state
   and returns a distinct next state. A borrow cannot advance it. The API
   specifies which state a failed transition returns. Check branches, loops
   and attempts to reuse a finished request. No runtime tag is needed.
7. **Structured tasks.** A scope owns all submitted jobs. Cancellation is
   cooperative. Request it on the first failure, join every child before
   reclaiming storage and report errors in submission order. A result stays
   valid through the join. Test partial submission and failure with a live
   sibling using synchronization, never delays.
8. **Budgets.** Reuse the nonblocking and no-allocation effect graph.
   A stack limit is a bound on the longest live chain, not the sum of
   siblings. Use final frame sizes for the selected target. Report the
   failing call path. Reject unknown bounds, recursion and unproven indirect
   calls instead of claiming a finite budget. Test the exact boundary.

## Data boundaries

9. **Wire records.** Derive a bounded reader, writer and encoded size from
   a record with byte order, magic and count relationships. Stored bytes
   never include host padding. Validate counts before multiplying. Report
   field, element, offset, required and available bytes. A failure cannot
   publish a partial result. Test truncation at each byte and round trips.
10. **Reversible readers.** An alternative starts at a saved cursor.
    A soft failure restores it. A cut commits the choice so a malformed
    hexadecimal number cannot fall back to decimal. Keep the furthest
    failure with deterministic tie breaking. Test nesting and end of input.
11. **Record migrations.** Match fields by name or explicit rename note.
    Default new fields, reject ambiguous consumption, require a declaration
    for every dropped field and a typed conversion for changed types.
    Generate direct assignments. Test two renames from one source and an
    otherwise silent loss.

## Evidence and reproducibility

12. **Incremental results.** Caller-owned nodes remember dependency revisions
    and the first reason for invalidation. Publish after successful computation.
    Stop invalidation when the result is unchanged. Check cycles, failed
    recomputation and a theme change that leaves parsing untouched.
13. **Record and replay.** Instrument injected time, input and external
    results. Store ordered typed events in caller-owned storage. Replay
    never reaches the live provider. Report the first divergent event,
    its source and extra or missing events. Test exhaustion and wrong order.
14. **Property checks.** Generate values from a seed and field descriptors.
    Let a domain predicate filter candidates. Minimize a failure with a
    bounded deterministic search. Preserve the failing property and print
    a reusable literal, seed and case. Test a deliberately broken round trip.
15. **Compiler explanations.** Report decisions made by the actual lowering
    and optimization passes, with source location, vector width, tails,
    bounds checks and copies. A target-specific assertion must check the
    emitted decision. Never infer success from a source annotation. Verify
    a vectorized loop and a scalar counterexample. Normal builds stay quiet.

## Boundaries of the implementation

The parser recognizes `find`, `next`, `commit` and `with` from context.
Reserving these words breaks existing variable names. A search borrows
an array or slice. The checker rejects temporary arrays and slice literals.
The caller still owns the lifetime of storage behind a returned slice.

An update group accepts scalar numbers and booleans up to eight bytes.
All numeric slices share one element type and length. Scratch capacity is
the row count times the number of slice destinations. Check it by division
before computing byte offsets. The group stages assignments, not arbitrary
side effects from procedures called by their expressions.

`with` resolves one release procedure in the owner's module. A deferred
release reserves the owner, so a consuming call cannot also take it.
The checker follows local aliases and direct transitions. Indirect callees
remain responsible for keeping borrowed pointers within scope. The first
result carries the new state because a multi-binding associates its first
name with the call. A task group uses one thread per submitted slot and
joins the submitted prefix even when the next submission fails.

The stack check uses amd64 frame data after instruction selection. It counts
the return address, saved registers and outgoing arguments on each path.
An error handler can introduce an unknown call. Assert vectorization only
for an optimized target. The assertion counts transformed loops, not
hand-written vector instructions or independent operations packed together.

Wire fields use unsigned integers and bounded arrays. A count names an
earlier field so the reader never needs to scan ahead. A writer checks
the full record before publishing bytes. Migrations take a destination
value so the caller can supply defaults without a second annotation language.

Memo nodes form a fixed graph. Refresh visits the reachable subgraph and
reuses unchanged values. Replay borrows immutable payloads and compares
source names in order. Property generation covers integer and boolean
fields up to 64 bits. Shrinking tries smaller magnitudes within a fixed
attempt budget. A non-monotone predicate can have a smaller counterexample.

## Validation order

Use semantic tests before profiling. Validate the self-hosted compiler,
cross-target checks, generated examples and applications together. Only
then collect profiles and compare optimized builds on identical inputs.

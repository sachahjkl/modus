# Composition without hidden allocation

## Values and iteration

- Contextual arrays: the destination supplies the element type and any required length.
  Without a destination, [infer the element type](inferred_literals.md) or specify it with `Point.[...]`.
- Computed arrays take their length from constant bounds or a [fixed array](collection_yield.md).
  Evaluate the body once per element, in order. Runtime values do not change the result type.
- Decomposition: `x, y, ..rest := point` evaluates its source once.
  For fixed arrays the tail is a fixed array. Reject excess bindings.
  Preserve the existing rules for multiple procedure results.
- Simultaneous iteration reuses the named zip loop, including its shortest
  length rule. For implicit zip loops, `it.0` and `it.1` identify the
  elements. Share one index. Keep explicit names for mutable references.
- Column views: `players[:].health` retains the source lifetime and stride.
  Indexing aliases the field. Never pass a strided view as a contiguous slice.
- Bulk assignment: `dst[:] = a[:] * scale + b[:]` evaluates operands once.
  Require equal lengths before writing. Permit exact self-aliasing. Reject
  partial overlap before writing instead of allocating a hidden temporary.
  Keep the resulting loop visible to the vectorizer.

## Compile-time code

- Use exhaustive switch expressions and existing payload patterns for
  tagged unions. Missing variants must fail when the union grows.
- Filter and reorder descriptors in an ordinary procedure. Specialize
  `#for field in #run saved_fields(Player)` by owner and index.
- `#assert(!compiles(expr))` checks a construct without executing it.
  Neither suppressed diagnostics nor tentative bindings can escape.
  Do not convert an internal compiler failure into a negative answer.
- Derive code with typed `#code` and `#insert`. Preserve the source of
  inserted expressions and the lexical scope of the insertion site.
  A generator returns the identity of a quoted node. The interpreter checks
  the file and node before recovering its source range. No address of the
  host program enters the IR. Use descriptors instead of formatting text.

## Effects and quantities

- `#no_alloc` forbids allocation through the transitive call graph,
  including recursion. Unknown indirect calls need a proven contract.
  Reuse effect propagation. A procedure name cannot prove an effect.
- In `12 * metre / second`, multiply and divide by adding and subtracting
  dimension exponents. Require equal dimensions for addition. Prefer
  generic library types with scalar storage and no runtime unit tags.

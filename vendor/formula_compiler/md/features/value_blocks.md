# Value blocks

A temporary needed to compute one value belongs inside its initializer. Do not model this scope as a closure:
an early return and an error propagation still leave the enclosing procedure. A defer belongs to the block.
Capture the last expression before unwinding the scope, including for an aggregate backed by a mutable local.
The result is a value, never a reference to the final expression's storage.

Use the yield block split between a statement prefix and a final expression. Keep a distinct node because
a yield block has a restricted statement grammar and belongs to an iteration. A bare brace in expression
position still denotes a compound literal unless it has an unambiguous statement marker. In particular,
keep empty, positional and named literals. Use a contextual literal with a dot to end a block with a record.

In expression position, prefix `if` requires braced arms and an `else`. Its arms are value blocks even for
a single expression. Reuse the conditional expression node, branch type rules and lazy evaluation.
Keep ordinary statement `if` and postfix conditionals. A block never changes the target of `return`.
For an error summary, collect explicit exits from the prefix and follow the final value on fallthrough.
Keep its source location, so the two arms of a conditional have distinct evidence.

Offer a migration only when all paths initialize one fresh local exactly once and the new expression preserves
its type, evaluation order, scope and cleanup. Keep comments and skip uncertain edits. The CLI and editor
must use the same checked edits. Do not rewrite an existing concise conditional for style alone.

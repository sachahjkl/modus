# Yield blocks

A computed array can use a block after `yield` to compute one element. Range and fixed-array sources keep their existing evaluation order and length rules.

An unprefixed brace after `yield` starts a block when a top-level `:=`, `::` or `;` marks a statement. A leading single-name typed declaration or a statement-only keyword also selects the block grammar. Markers in nested expressions do not select a block. Without a marker, the brace keeps its meaning as a compound literal, including empty, positional and named forms. Use `.{...}` to return a contextual compound literal from a block.

The block has a lexical scope inside the iteration bindings. It runs its statements in order, then evaluates its final expression once with the element type as context. The result uses the existing element destination. No procedure, closure or extra source evaluation is involved.

The block accepts local declarations, assignments and expression statements. It requires a final value and accepts a trailing semicolon. Statement control flow and fallible block handlers are errors. Calls and value-producing expressions keep their ordinary semantics.

Native code and `#run` use the same loop and statement lowering. The constant folder does not execute block statements. Use `#run` to compute a constant with a yield block.

# Proving an index before lowering

Effect analysis must account for the assertion hook even in debug builds. It cannot depend on release IR.
For a literal index, use the same inequalities as [the IR proof](program_properties.md).
After `if len(data) < K do return ...`, the next return can read indices below K.
For `<=`, accept K itself without forming K + 1.

Use the checked binding of the builtin and the identity of an ordinary slice local.
Start with a parameter at entry or a fresh local immediately before the guard.
This keeps aliases to the descriptor out of the proof. A copy of the slice can still share its elements.
Require an unconditional exit on the short path. Reject intervening statements and calls inside the result.
Only inspect the first return expression. Later results can follow arbitrary effects.

Bound the statement and expression walks per query. A long procedure or a deep result must not turn
one query per index into a quadratic traversal. If the budget runs out, keep the hook.
This proof does not remove a runtime check or assert a fact about the reader's result.

# Field shorthand

A bare `.name` entry in a record literal can fill the field `name` from the expression `name` in the surrounding scope. It follows named initializer rules: the entry does not advance the positional cursor and can appear beside explicit named entries.

The parser cannot decide the meaning of `.name`. It keeps the implicit enum expression and reserves an identifier node for the named interpretation. The checker uses the record type before it chooses between the two interpretations. After this choice, the named interpretation uses the same representation as `name = name`, including for constant evaluation and native lowering.

A worker can rewrite entries inside its own parsed body. Keep a bounded undo log for that body's AST edits, separate from its type and symbol annotations. If the check defers, restore the selectors before the serial retry so it can resolve both interpretations again. If a body has no known exclusive node range or needs more undo space, use the serial path.

If `.name` denotes a member of the next positional field's enum, it retains that positional meaning. If the record also has a field called `name`, the checker diagnoses the ambiguity. Write `name = name` for field shorthand or qualify the enum member to request a positional value.

If neither interpretation applies, the checker reports an unknown field. If the field exists but the same-name value is absent or incompatible, normal expression checks report that error. A shorthand entry and a second initializer of the same field are an error.

In array, slice, vector and bit set literals, `.name` remains an expression. The shorthand requires a record type, whether explicit or supplied by the context.

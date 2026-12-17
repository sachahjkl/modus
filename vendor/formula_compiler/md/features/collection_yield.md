# Collection yield

`int.[for row, index in rows yield row.x + index]` takes its result length from the fixed array type of `rows`. The element type remains explicit. The optional second binding is the zero-based index of an ordinary array.

Evaluate the collection once before the result loop, even when its length is zero. Use the storage of an lvalue and materialize an rvalue once, as in an ordinary collection loop. Bind each element by value when the loop reaches it. A write through an alias can change an element that the loop has not reached. The collection expression uses the outer scope.

For self-assignment, the ordinary assignment path holds the result in a temporary. It writes the destination after the loop so the result does not replace source elements during iteration.

Use the existing computed array loop and constant evaluator. The static result type needs the collection type, not its contents. A constant result still requires constant evaluation of the collection and the body.

Keep the constant-bound range form. Reject collections with runtime length, enumerated or structure-of-arrays storage, and reference bindings. Apply the existing array size limit and the constant folder's limit of 65,536 elements. No implicit allocation or result element inference is needed.

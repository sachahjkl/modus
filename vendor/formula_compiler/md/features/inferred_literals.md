# Inferred bracket literals

A bracket literal without a destination has one fixed array slot for each
element. The checker uses the element expressions to choose one type.
Concrete element types must agree. Untyped values take that type when they
fit it. With only untyped scalar values, use their normal default type.
An untyped integer and an untyped float share the float default.

An implicit selector, an untyped record literal, `nil` or `---` cannot
choose an element type alone. Check those values once the element type is
known. An empty literal also needs a destination.

A nested bracket literal infers its own fixed array type. For example,
`[[1, 2], [3, 4]]` is a `[2][2]int`. Sibling arrays must have the same
type. Inference neither pads rows nor broadcasts scalars into them.
An explicit array or slice destination supplies the type for the whole
literal and each nested element.

A bracket literal after a bare `for` supplies a collection. The condition
of a three-part `for` still expects `bool`.

Use the compound literal checker's existing walk for inference so deep
literals keep their pending work off the thread stack. The checker revisits
only elements that need the inferred type. Constants, `#run`, and runtime
lowering then use the same fixed array type.

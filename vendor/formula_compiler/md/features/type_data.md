# Types as data and collection syntax

The author wants the same data model in ordinary code and in `#run`.
The compiler knows the types. A library can search, filter and group descriptors.
Adding a query must not require adding a directive to the parser.

## Iteration and literals

`values := int.[10, 20, 30]` constructs a fixed array of three integers.
Keep explicit lengths, indexed elements, slices and record literals distinct.
The type before the dot describes one element. Infer the length as for the
former counted literal, including gaps and nested literals.

`for table { use(it, it_index) }` names the value and zero-based index
of a collection. Resolve the expression once, outside the two bindings.
The innermost implicit iteration owns both names. A named loop keeps its
explicit names. A boolean expression remains a condition evaluated on each
iteration. Never guess from the spelling or the use of names in the body.
Use the existing collection lowering. No boxing, implicit copy of a table,
or additional work per element for an unused index.

## Descriptors

`type_info(T)` gives a pointer to a stable descriptor. Use `info.fields`
for records and `info.variants` for enums and unions. Preserve names, types,
offsets, layout, variant values, tags and typed notes. Give readers a view
of compiler-owned data, never a pointer into mutable checker storage.
Group records by kind and keep each range of fields contiguous. Keep a
compact index of type IDs and record positions in ID order. A lookup can
search this index without reading unrelated descriptors or storing one
relocation per type. Resolve
recursive types by identity. Publish a descriptor only after layout is known.
Keep target sizes independent of the host. A compile-time query alone must
not make the executable carry reflection tables. Emit only reachable data.

Collect descriptors from checked type expressions and stored type IDs, not the spelling of an unchecked call.
A generic constraint can evaluate the same operand for several trial bindings.
Its last annotation names one trial, not a type that the program selected.
Constants, including aggregate fields, keep the IDs of their materialized values.

Use ordinary loops to inspect homogeneous descriptors. Use `#for` to specialize
a body per constant element before type checking. Keep typed field access
`value.(field)`, including writes and address-taking. Discard dead `#if`
arms before checking them. Support computed collections, not just syntax
that names a field range. Keep `#run`, `#if`, `#insert` and explicit names.
Replace `#fields(T)`, `#variants(T)` and redundant host field queries as
their consumers move to the public model. Keep type identity distinct from
the address of a descriptor. Never expose allocation order as a type key.

## Migration and acceptance

Ship `formula migrate` with preview, `--check` and `--apply` for multiple
roots. Preserve comments, formatting and strings. Parse source constructs;
report ambiguous edits with locations. A second pass must produce no edits.
Do not silently edit generated outputs, dependencies or embedded source text.
Include the generator inputs and documentation examples in the review.

Bootstrap the reader before migrating its own sources. Verify the seed,
debug and release fixed points, deterministic output at one and sixteen
threads, Linux, Windows, cross-target layout and the downstream builds.
Remove old surface forms after the transition. Keep recognition of old
sources in the migrator. Coordinate the consumers in Trame's roadmap.

Separate decisions: contextual array literals, procedure literal syntax,
calling conventions, pointer spelling, specialization and relative pointers.
Changing them requires its own examples, ambiguity analysis and migration.

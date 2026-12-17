# Type identifiers from values

`typeid_of(value)` returns the identifier of the value's static type. It uses the same default types and procedure type identity as `typeid_of(type_of(value))`. The operand is checked without executing it.

A type operand keeps its meaning. A named type, a type parameter, or an instance of a parametric type names the type whose identifier the call returns. An expression of type `typeid` is a value operand unless it names a type.

The checker resolves the operand once per checked call. It records the resolved type on the operand, where the IR lowering and the runtime type descriptor collector already read it. Constant evaluation uses the same resolution as body checking.

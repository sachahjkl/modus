# Pattern matching

Status: **Decided by the owner on 2026-12-02, implemented** (`src/check_pattern.c`, `lower_switch_patterns` in `src/lower.c`, `tests/match.fm`, `tests/error_match_*.fm`). The decisions of the owner:

1. Patterns go in the cases of `switch`; there is no `match` keyword.
2. The guard is `case P if cond:`.
3. `x is P` is an operator and a new keyword; the translator renames the Odin names `is`.
4. In a pattern, a constant name compares, a variable name is an error, and any other name binds a local.
5. A switch with patterns on a record covers each case, as on a union or an enumeration; `#partial` opts out.
6. `switch` also works as a value-producing expression without a `match` keyword or block expressions.

This file gives patterns in the cases of `switch`, a guard on a case, and a test operator `is`. Section "Decisions of the implementation" lists what the implementation decided where this design said nothing.

## What exists today

- **Type switch**: `switch v in u` gives `v` a copy of the variant; `switch &v in u` names the variant in `u`. A case lists types (`case A, B:`) or `nil`. A case with two types gives `v` the type of the union.
- **Value switch**: constants, lists (`case 2, 3:`), ranges (`case 0..<10:`, `case 5..=8:`), `case:` as the default, `fallthrough`, and `switch { case cond: }`.
- **Completeness**: a switch on an enumeration or a union handles each member, or it says `#partial` (`tests/error_switch_incomplete.fm`). A type switch, `switch v in s`, too: each variant has a case, or the switch has a `case:` or says `#partial`; `nil` needs no case, as in a switch on the value. Until 2026-12-11 a type switch checked no variant (`tests/error_type_switch_cases.fm`); the compiler, the library, the tests and the 184 modules of modus that build held no incomplete one.
- **Expressions**: `u.(T)` traps when `u` does not hold `T`, after the handler of the context gets "the union does not hold T" and the place; `m.?` on an empty union gives "the union holds no value". `v, ok := u.(T)`, `u.?`, `or_else` and `or_return` give the variant and a boolean.

modus uses only these forms. The translator writes only these forms. Nothing in this file is required by translated code.

## The problem

**A condition on a field of a variant needs a nested `if` and a repeated default.**

```
switch v in event {
case Key:
	if v.code == .Escape && v.pressed {
		quit()
	} else {
		forward(v)
	}
case Mouse:
	forward_mouse(v)
case nil:
}
```

**A union inside a record inside a union needs one switch for each level.** Each level repeats the default work. An inner switch that says `#partial` loses the completeness check.

```
switch m in message {
case Request:
	switch b in m.body {
	case Text:
		if len(b.bytes) == 0 do return .Empty
		return parse_text(b)
	case Binary:
		return .Unsupported
	case nil:
		return .Empty
	}
case Reply:
	return .Unexpected
}
```

**A test of a variant in an expression needs a statement.** `_, ok := u.(Circle)` cannot stand in an `&&` chain or in a `for` condition, and it tests one level only.

```
_, is_circle := shape.(Circle)
if is_circle && count > 0 { ... }
```

## Candidate forms

**(a) A new `match` keyword**, as a statement and an expression, with destructuring patterns:

```
area := match shape {
	Circle{radius = r} => 3 * r * r,
	Square{side = s}   => s * s,
}
```

Cost: a new keyword, which the translator must rename where Odin code uses `match` as a name. Two statements that choose a case (`switch` and `match`), with two sets of rules for `fallthrough`, `break` and completeness. The expression form needs block expressions, which formula does not have.

**(b) Guards**: `case P if cond:` or `case P where cond:`. `where` already means a condition that runs at compile time on a procedure, so a runtime guard with that word gives one word two meanings. `if` after a case label is free today: no case label ends with `if`.

**(c) A test in expressions**: `x in Circle` or `x is Circle{radius = 0}`. `in` already tests a member of a bit set (`.Read in flags`). `shape in Circle` reads as membership in a type and mixes two meanings. `is` is a new keyword.

**(d) Patterns in the cases of the existing `switch`.** No new statement. The type switch and the value switch become two uses of one rule: a case label is a list of patterns. Each label of today is already a pattern.

### Recommendation

Take (d), the guard of (b) with `if`, and the test of (c) with `is` and no bindings.

- **(d)** keeps one statement, one set of rules for `break`, `fallthrough` and `#partial`, and the form of Odin. Each switch of today keeps its meaning.
- **`case P if cond:`** adds the one thing that a pattern cannot say: a condition on two bindings, or on a variable.
- **`x is P`** is a boolean expression. It has no bindings, so it needs no scope rule inside `&&` and `||`. A binding needs a `switch`, or the `v, ok := u.(T)` of today.
- **Value-producing `switch` expressions.** `switch` produces a value directly in expression position without adding a `match` keyword or block expressions. See "Switch expressions" below.

The examples above, in the recommended form:

```
switch v in event {
case Key{code = .Escape, pressed = true}:
	quit()
case Key:
	forward(v)
case Mouse:
	forward_mouse(v)
case nil:
}

switch message {
case Request{body = Text{bytes = b}} if len(b) > 0: return parse_text(b)
case Request{body = Text}, Request{body = nil}:      return .Empty
case Request{body = Binary}:                         return .Unsupported
case Reply:                                          return .Unexpected
}

if shape is Circle && count > 0 { ... }
```

## The patterns

| Pattern | Matches | Example |
|---|---|---|
| Constant expression | a value equal by `==` of its type | `0`, `'a'`, `"get"`, `.Escape`, `MAX_DEPTH` |
| Range | a value in the range | `0..<10`, `'a'..='z'` |
| `nil` | a union with no variant | `case nil:` |
| `_` | any value, no binding | `Point{x = _, y = 0}` |
| Name | any value, binds a copy | `Point{x = 0, y = h}` |
| `&name` | any value, binds a reference into the scrutinee | `Circle{radius = &r}` |
| Type of a variant | the union holds that variant | `Circle`, `int` |
| `T(p)` | the union holds `T`, and its value matches `p` | `int(0..<10)`, `int(n)` |
| `T{f = p, ...}` | the variant or the record `T`, each named field matching | `Key{code = .Escape}` |
| `[N]T{p, ...}` | a fixed array, each element matching | `[3]u8{0, _, n}` |
| `P1, P2` (top level) | `P1` or `P2` | `case 2, 3:` |

- **A name in a pattern is a constant or a binding.** A name that resolves to a constant (`::`) compares. A name that resolves to a variable is an error: "a pattern compares constants", with `help: compare a variable in a guard`. Any other name binds.
- **`f` alone in a record pattern is `f = f`**: it binds the field to a local with the name of the field.
- **Record patterns name their fields.** A field that the pattern does not name matches anything. Positional record patterns are refused: a change of the order of the fields in the declaration changes their meaning silently.
- **`T{...}` on a scrutinee of type `T`** tests only the fields. On a union, it tests the variant first.
- **A distinct type** matches with the `==` of its base type. Constants convert as in a comparison.

## Semantics

### The order of the tests

- **The scrutinee is evaluated once**, before the first test, as in a switch today.
- **The first case whose pattern matches and whose guard is true runs.** The order of the cases is the order of the source.
- **A pattern reads fields and tags only.** It calls no procedure, follows no pointer, and has no effect. So the compiler can test the places in any order, and the result is the same.
- **A guard runs only after its pattern matched**, at most once, in the order of the cases. Its bindings exist when it runs.
- **`==` of the field type** compares a field with a constant. A float uses the `==` of floats: `NaN` matches no constant, and `-0.0` matches `0.0`. A string compares its bytes. A record or an array in a constant position compares with the `==` of its type, which must exist.

### Completeness

- **A switch on a union or an enumeration is complete**, or it says `#partial`. This rule exists today. It now looks inside the patterns: `Key{pressed = true}` alone does not cover `Key`.
- **A split of a record variant on a union field covers each tag of that union, of any count of variants**: the checker keeps one entry for each tag in the arena (`covered_sub_union`). Before 2026-12-09 it kept 64 bits, and the mask of a union of 63 variants or more shifted by 64 or more, which x86-64 takes modulo 64: a split that left out a variant passed with no error (`tests/error_match_split_wide_union.fm`). Two splits of one variant on fields of two different union types cover nothing together.
- **A switch on a record or a fixed array is complete**, or it says `#partial`.
- **A field of an integer, a float or a string type is covered only by `_`, a binding, or `case:`.** Ranges do not cover an integer type, so the check never counts values.
- **A `bool` field is covered by `true` and `false`.** An enumeration field is covered by its members. A union field is covered by its variants, and `nil` when the union has `nil`.
- **A switch on an integer, a float or a string keeps the rule of today**: no completeness is required.
- **A guarded case covers nothing.** The checker does not reason about conditions. A switch on an enumeration that needs patterns (a guard, `_`, a binding) counts its members as the switch of today does (`enum_pattern_cover`); before 2026-12-10 it counted none, so a member that only a guarded case named passed with no error.
- **A case that earlier cases cover is an error**: "the case `Point{x = 0}` is never reached", with a note at the case that covers it.
- **A missing case gives one example** of a value that no case matches: "the switch does not handle `Request{body = Binary}`".
- **A value read from memory can name no member of an enumeration** ([language.md](language.md), "Enumerations"). A complete switch with no `case:` then runs no case, as today.

### Bindings

- **The scope of a binding is its case**: its guard and its body. It does not reach the next case.
- **A binding by name is a copy** of the part, as `switch v in u` today.
- **`&name` is a reference into the scrutinee**, as `switch &v in u` today. The scrutinee must be addressable. A write through the reference changes the scrutinee.
- **The alternatives of one case bind the same names with the same types.** `case Circle{radius = r}, Square{side = r}:` is valid when both fields have one type.
- **A binding that the case does not use is an error**, with a help that proposes the closest constant name. Reason: a misspelled constant becomes a binding that matches anything, and the unused binding is how the author learns it.
- **`switch v in u`** keeps its meaning with patterns: `v` has the type of the variant of the case, and the patterns of the case add their own bindings.

### Control

- **`break`** leaves the switch, as today.
- **`fallthrough`** goes into the body of the next case in the order of the source, a `case:` in the middle included, as in Odin. The next case must have no bindings: their values do not exist on that path.
- **`defer`** in a case body runs at the end of that body, as in any block. A guard is an expression and holds no `defer`.
- **The context** is not read by a pattern. A guard is an expression and reads the context as any expression does.

### The lowering

- **A switch with patterns lowers to a chain of tests**: tests of tags, comparisons with constants and range tests, then a jump to the body of the case. The IR is the IR of today's switch and `if` chains. No runtime procedure and no runtime type information is added.
- **The chain tests one place at a time**: the cases in the order of the source, the alternatives of a case in their order, and in a pattern each place depth first, the fields of a record in the order of its declaration. Reason: a fixed rule keeps the output a function of the source. The chain does not share a test between two cases: a tree that merges them is an optimisation for later, when a measure asks for it.
- **A body is one block**, reached by jumps. The chain can repeat tests, never bodies, so the size of the code grows with the tests and not with the bodies.
- **A guard is a branch inside the tree.** When it is false, the tree goes on to the cases after it.
- **A value switch on dense constants** keeps the lowering of today.

### `is`

- **`x is P` is `true` when `P` matches `x`.** `P` has no binding: each name in it must be a constant. It lowers as a switch with two cases.
- **Its precedence is the precedence of `==`.** `a is Circle && b > 0` is `(a is Circle) && (b > 0)`. A range on its right is a pattern: `n is 0..<10`.

## Switch expressions

`switch` produces a value when it appears in expression position. It reuses the header syntax of `switch` statements without introducing a `match` keyword or block expressions.

### Syntax

- **Headers**: a `switch` expression supports the same headers as a `switch` statement: value switch (`switch subject { ... }`), type switch (`switch v in union_expr { ... }` and `switch &v in union_expr { ... }`), tagless condition switch (`switch { case cond: ... }`), and an optional init statement (`switch x := compute(); x { ... }`).
- **Arms**: each arm has the form `case <patterns/labels> [if guard]: <arm>` or `case: <arm>`. Arms are separated by newlines or `;`.
- **Arm body**: `<arm>` is either one value expression (including compound literals, `unreachable()`, `panic(...)`, or a nested `switch` expression) or one diverging statement (`return`, `break`, or `continue`). Multiple statements in one arm are a parse error. An empty arm is an error.

### Completeness and control

- **Always exhaustive**: a `switch` expression must handle every possible value of its subject. `#partial` is forbidden on a `switch` expression.
- **Enumerations and booleans**: every member (`enum`) or both `true` and `false` (`bool`) must be covered unless a `case:` default or irrefutable catchall is present.
- **Unions**: every variant must be covered. For a nullable union (without `#no_nil`), `nil` must also be covered by `case nil:`, `case:`, or an irrefutable catchall because every path must produce a value.
- **Records, arrays, and open types**: pattern switches on records or fixed arrays must cover all values; open types (integers, floats, strings, pointers) and tagless condition switches must include a `case:` default (or irrefutable catchall).
- **Control flow**: `fallthrough` is forbidden in a `switch` expression. `break` and `continue` inside an arm target the enclosing loop or enclosing `switch` statement, not the `switch` expression itself.

### Typing

- **Expected type propagation**: when an expected type exists (such as an annotated variable, a `return`, or a call argument), each arm expression checks against that expected type. This allows untyped literals, enum shorthands (`.Member`), union variants, and untyped compound literals (`{1, 2}`) to infer directly.
- **Arm unification**: with no expected type, the result type comes from unifying all non-diverging arms using the same untyped promotion and assignability rules as `a if c else b`. Incompatible arm types are an error.
- **Diverging arms**: arms that diverge (`return`, `break`, `continue`, `trap()`, `unreachable()`, `panic(...)`, `#noreturn` calls, or an all-diverging nested `switch` expression) do not constrain the result type. If all arms diverge and an expected type exists, the expression takes that type; inside an outer `switch` arm it diverges (`void`); otherwise it is an error.

### Lowering

- **Shared switch lowering**: value switches, jump tables, type switches, and pattern switches reuse `lower_switch.fm`.
- **Values**: aggregates write each non-diverging arm directly into the destination address (`dst_addr`) with no extra copy. Scalars and 128-bit integers write each non-diverging arm into a result slot and load after the merge block; `--release` SROA promotes the slot to SSA registers.
- **No-match trap**: an exhaustive `switch` expression with no `case:` default traps if a corrupted memory value matches no case, so the result storage is never uninitialized. Diverging arms never jump to the merge block.
- **Compile-time execution**: `#run` executes the lowered IR directly, matching debug and `--release`.

## Refused alternatives

- **The algebraic data types of Rust** (`enum` with payloads, a new declaration form). The union of Odin already holds a tag and variants, with the layout of Odin. A second sum type gives two layouts for one idea.
- **View patterns of Haskell, and patterns that call a procedure.** A call in a pattern hides work, can have effects, and makes the order of the tests observable.
- **Patterns that allocate or copy into new memory** (the rest of a list as a new list). No hidden allocation.
- **Patterns on slices of any length** (`[first, ..rest]`). The test reads a length and memory behind a pointer. `len(s)` in a guard, then an index, says the same with the bounds checks visible.
- **Patterns through pointers** (`^Node{...}`). A nil pointer traps inside a test, and the order of the tests becomes observable.
- **Regex-like patterns on strings.** A string compares its bytes with a constant. A parser is a procedure.
- **`|` inside a pattern** (`x = 1 | 2`). `1 | 2` is the constant 3 in an expression. Alternatives stay at the top level of a case, and ranges cover the rest.
- **Positional record patterns** (`Point{0, y}`). See "The patterns".
- **A `match` keyword.** See "Candidate forms", (a). `switch` itself serves as both statement and value-producing expression.
- **`where` for a runtime guard.** `where` stays a compile-time condition.

## Effects on the compiler

- **Parser**: a pattern node for each row of the table of "The patterns". A case label parses as a pattern list, then an optional `if` and an expression. The labels of today parse to the same nodes as now (constant, range, type, `nil`), so the checker sees them as patterns with no change of meaning. `is` is a binary operator whose right side parses as a pattern.
- **Checker**: the type of each pattern against the type of its place, the constant or binding rule for names, the scope of the bindings, the same bindings in each alternative, the unused binding, completeness and unreachable cases. Completeness is the usefulness check of a pattern matrix (Maranget, "Warnings for pattern matching", 2007). Its cost grows with the count of cases times the depth of the patterns. The switches of modus have no nested patterns, so they cost what they cost today.
- **Lowering**: the chain of tests of "The lowering", on the blocks and branches of today.
- **Diagnostics**: each error has the span of its pattern or its case, in the form of [diagnostics.md](diagnostics.md). A missing case names one example value. An unreachable case has a `note:` at the case that covers it.
- **Translator**: no change for the patterns and the guard. Odin has none of these forms, and the translated code uses none. `is` is a keyword: the translator renames an Odin name `is`, as it renames each other name that formula reserves, and its report counts them.

### The tests that prove it

- `tests/match.fm`: each row of the table of patterns, run on values that match and values that do not.
- The order: two cases that both match; the first runs.
- A guard that is false falls to the next case. A counter in a guard shows that it runs at most once.
- `&r` in a record pattern: a write changes the scrutinee.
- `fallthrough` into a case with no bindings; the error for a case with bindings is in `tests/error_match_binding.fm`.
- `#run` of the same procedures, so the interpreter runs the chain of tests too.
- A float field against `NaN`, and a string field against a constant string.
- `tests/error_match_incomplete.fm`: a nested variant is missing, and the message names it.
- `tests/error_match_unreachable.fm`: a case after `_`, with the note at the covering case.
- `tests/error_match_variable.fm`: a variable name in a pattern.
- `tests/error_match_binding.fm`: a misspelled constant becomes an unused binding, and the help names the constant.
- `formula test` already compares the bytes of the clang and the chibicc compilers for each `tests/*.fm`, so it checks that the chain of tests is deterministic.

## Decisions of the implementation

The owner answered the open questions of this design with the six decisions at the top of this file. The implementation took these other decisions.

1. **A switch of today keeps its check and its lowering.** A switch takes the rules of this file when it uses a form that only a pattern has: a guard, `_`, a name that no scope declares, `&name`, `T{...}`, `T(p)` in a type switch, or a value switch on a union, a record or a fixed array. Reason: each switch of modus keeps its meaning and its bytes. Consequence: a variable in a case of a switch of today keeps the meaning of Odin, a comparison at run time; decision 4 applies in a switch with patterns and in `x is P`.
2. **In a case label, `if` after a pattern starts the guard.** A ternary `a if c else b` in a case label needs parentheses.
3. **`T{...}` in the head of an `if`, a `for` or a `switch` needs parentheses**, as any compound literal there: `if (e is Mouse{x = 3}) { ... }`. `if e is Key && n > 0` needs none.
4. **`f` alone in a record pattern always binds**, even when a constant `f` exists: it is the short form of `f = f` for a binding.
5. **A binding by name takes no value**, as the name of `switch v in u`: a write to the copy says nothing. A write goes through `&name`.
6. **The tests read the value of the switch once.** With `&name`, they read the variable itself. Else, when a case has a guard and the value lives in memory, they read a copy: a guard can change the variable between two tests.
7. **The name of `switch v in u` exists in the guard.** It is bound after the tests of the case and again at the start of the body, so a `fallthrough` into the case still binds it.
8. **What covers what.** A constant of a boolean or a member of an enumeration is a constructor. Any other constant and each range cover nothing, also a range of an enumeration, so the check never counts values. Two such constants never cover each other: an unreachable case among them is not found. The default case `case:` is never unreachable: a value of an enumeration read from memory can name no member.
9. **A variable in a pattern covers nothing** after its error, so no case after it is reported as unreachable too.
10. **The help of an unused binding** names the closest name in scope, a constant or not.
11. **A switch of today with one variant twice is an error**: "another case has this variant", as Odin.
12. **A switch with no value has no guard**: its cases are conditions already.
13. **The diagnostics** ([diagnostics.md](diagnostics.md), "Suggestions and notes"): "the switch on `Message` does not handle each value" with the note "no case handles `Request{body = Binary}`" and ``help: add a case, a `case:` for the other values, or `#partial` ``; "the case `int(0)` is never reached", at its pattern, with the note "the case at line N matches each of its values", or "the cases above match each value" for a `_` after cases that cover each value; "a pattern compares constants", with `help: compare a variable in a guard`; "the case does not use the binding `MAX_DEPHT`", at the binding, with the help of the closest constant; "fallthrough goes into a case with bindings"; "x is P binds no name".
14. **A pattern never waits on a missing name.** A name that no scope declares binds, also in a round where the build program can still add declarations ([metaprogramming.md](metaprogramming.md)). A name that a later round declares as a constant changes nothing in a body that is checked already; the unused binding tells it.

# Flag sets: `.Read | .Write`

A flag set is a set of members of one enum, written `.Read | .Write`: no member twice, and no order. A module describes a parameter that takes one as the type `Enum_Set`, and a call carries it as one word of bits, as a `bit_set` of Odin. The console and a declaration read it with the one parser.

The terms Flag set, Enum parameter and Member are in [`docs/glossary/code.md`](../../../docs/glossary/code.md). The enum parameters are [enum_parameters.md](enum_parameters.md); the pipe operator is [pipe_operator.md](pipe_operator.md); the lexicons that grant stores are [lexicon_inputs.md](lexicon_inputs.md).

## The problem

`store("kiln", .Read, .Write)` gives the rights of a store as two more arguments. The count of the arguments then depends on the rights, a name of the evaluation takes a list of members that no description states, and an export of a module has no way to take a set: an Enum parameter takes one member. The rights of a handle, the options of a call and the kinds of a filter are sets.

## The constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "22. General mechanisms, and a plain expression for each frequent task": one operator for each set, in the console and in a declaration.
- [enum_parameters.md](enum_parameters.md), "The chosen form": a member is named after a dot and typed by its receiver; the module file names the members.
- A closed set of choices is an enum, never a family of integer constants (the rules of the repository).
- One parser: the operator must not change the meaning of `|>` or `||`.

## The chosen form

### The operator

`a | b` gives the flag set of the members `a` and `b`. An operand is a member literal (`.Read`), a member that a variable or a result holds, or a flag set.

- **The token.** The scanner of `console_language` reads `|>` and `||` first, by the longest match, as today. A `|` that neither follows is the new token `Bar`. Today such a `|` is refused with `Lone_Bar`; it now has one meaning. `a |> f` and `a || b` do not change, and `a | > b` is a set whose second operand is missing.
- **The grammar.** `set = factor { "|" factor }`, one level above `*` and `/`: a set binds before any other binary operator, and members have no arithmetic, so no line of today changes its reading. A `|` with no left operand keeps the refusal `Lone_Bar`; a `|` with no right operand is `Line_Ends_Too_Soon`.
- **The value.** An untyped flag set holds the names of its members, as a member literal holds its name. Its receiver types it, as it types a member ([enum_parameters.md](enum_parameters.md)). A set of typed members has their enum.
- **The order and the repeats.** Two sets of the same members are one value, whatever their order. A member named twice is refused with `Set_Member_Twice`: `.Read | .Read` is a fault of the text, not a set of one.

### The description in a module file

- **The type `Enum_Set`** (`module.Type`, the word 8) is a parameter or a result that takes a flag set of one enum. Its detail is the detail of an Enum parameter: the index of the enum in the table `Enums`, and the index of its getter, which gives the set in use.
- **Why a type of the parameter, and not a mark of the enum.** One enum serves as one choice in one export and as a set in another, as `bit_set[Right]` and `Right` do in Odin. The parameter says which.
- **The word.** A call carries the set in a register: bit n is the member whose value is n. An enum that a `Enum_Set` names has member values from 0 to 63; `module.function_enums_check` refuses another value for it with `Bad_Member_Value`. `module.enum_type` cannot: it reads an enum, and one enum is a choice in one export and a set in another. The callee reads a `bit_set[E; u64]`, whose bits Odin numbers by the value of the member, with no offset. A word with a bit that names no member is refused at the border of the callee (`enum_word.set_of_argument`), as a word that names no member is; the console refuses such a result word (`module.enum_set_bits_fit`).
- **An empty set.** Lex has no literal of the empty set. An optional `Enum_Set` parameter that a call leaves out is the empty set ([enum_parameters.md](enum_parameters.md)); a parameter that is not optional must be given, and a call without it is refused with `Argument_Missing`.
- **A field of a record is never an `Enum_Set`**, as it is never an Enum.
- **The names of the evaluation** that take a set state it in the evaluator, with the same rules: `store(name, rights)` takes one set of `Store_Right`, `store("kiln", .Read | .Write)`, and one member alone is a set of one, `store("notes", .Read)`.

### The refusals

Each refusal names the place of the operand and the members that the enum has:

- **Two enums.** A set of typed members of two enums: `Set_Enums_Differ`, at the `|`. A member literal that the enum of its receiver does not have: `Member_Unknown`.
- **An enum that is no flag set.** A set given to an Enum parameter, or to any receiver that is no `Enum_Set`: `Not_A_Flag_Set`, with the type of the receiver. One member alone given to an Enum parameter stays a member.
- **An operand that is no member**: an integer, a text, a boolean, a record. `Set_Operand_Kind`; Lex has no bitwise or.
- **`.Read || .Write`**: the operands of `||` must be booleans, so it is refused, and the sentence names `|` for a set.
- **A member twice**: `Set_Member_Twice`.

### What the console shows

A set is drawn as its members joined by `|`, in the order of their values: `.Read | .Write`. The completion offers the members of the enum of the parameter after a `|`, less those already in the set. `|` has the color of an operator.

## The refused forms

- **The rights as more arguments (`.Read, .Write`).** The count of the arguments then depends on the value, and no description states the variadic part.
- **A list of members (`[.Read, .Write]`).** A list keeps an order and repeats, which a set has not; a list crosses no border ([declarations.md](declarations.md), "The functions of layer 4 as built").
- **A union member (`.Read_Write`).** One member for each combination: 2^n members for n flags.
- **`+` for a set.** `+` adds numbers and joins texts; a third meaning for one operator.
- **A set as an integer (`3`).** A number names no member, and the console cannot check it.
- **A repeat that is accepted.** `.Read | .Read` is a typo of another member in most texts.
- **A mark of a flag set on the enum.** One enum is a choice in one place and a set in another.

## As built

- **Two kinds of value.** `Flag_Set` is a set that no receiver typed: its member literals, kept in `list_items` in the byte order of their names, so two equal sets have one form and `=` compares them item by item. `Enum_Set` is a typed set: a host value with the word of bits, the module file and the index of its enum, as an `Enum` is. A typed operand of `|`, a getter result or a typed member, types the whole set.
- **The place of a refusal.** A refusal of a whole set, at the border or between two typed operands, points at its `|`, as a refusal of another binary operator does. A refusal of one member literal points at that member.
- **A set and the comparison.** `=` compares two untyped sets, or two typed sets of one enum. A typed set and an untyped one are refused with `Operator_Kinds`, as a typed and an untyped member are.
- **A set in a declaration.** A set crosses the border of a declaration as the rights of `store` only: `store_ref_make` keeps its members, and the output writes them as before. A set elsewhere in the output is `Unserializable_Value`. A pattern of `match` takes no set.
- **The readers.** A module file writes the type in its source as `bit_set[Name; u64]`, and a manifest as `enum_set(Name)`. The manual, the site and the signatures name it `Set(Name)`. `modustool call` takes one member, a set of one: the host has no `|`. The palette table and the settings have no control for a set.

## The subtle points

- **`|>` needs no space before `>`, and `|` needs none after it.** `a|>f` is a pipe and `a|b` a set: the scanner reads two bytes first.
- **The colors and the nested form of `|>`** read the token `Bar` as an operator; the nested form splits at `|>` only.

## State

Built: the token `Bar` and the grammar, the two kinds of value and the refusals, the type `Enum_Set` with its checks, its call border and its readers, `store(name, rights)`, the drawing of a set and the completion after a `|`.

Left: no export of the system takes a set yet, and the palette and the settings show no control for one.

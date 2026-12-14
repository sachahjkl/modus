# Lex: the language and runtime of modus

Lex is the one language of `modus` for both interactive console lines and pure declarative `.lex` files. One parser and one lazy evaluator execute both forms in two evaluation modes, and text always stops at the evaluator border.

## About this guide

**The idea in plain words.** A principal types expressions in the console and writes system or lexicon declarations in `.lex` files using one language. Commands are typed functions, never text pipelines. Every value has a checked kind, every refusal carries a source place and a reason, and no process parses text sent by another process.

**For whom.** A principal who runs commands or writes plans and lexicons, and a developer who works on `src/library/lex/lex_parser`, `src/library/lex/lex_evaluator`, `src/library/modus/contract/declaration_eval`, or `src/modules/system/declaration_eval`.

**Read before.** `docs/PROPERTIES.md`, "19. A command is a function: no text between processes", and `docs/CONSOLE.md`, "Lex". The terms Lex, syntax tree, evaluation mode, thunk, record literal, named argument, anonymous function, evaluation budget, and evaluation stack bound are in `docs/glossary/desktop.md`; plan, applied plan, declaration, pin, recipe, and lexicon are in `docs/glossary/code.md`; pipe operator, placeholder, condition, record stream, wiring, and body region are in `docs/glossary/communication.md`.

## 1. What Lex is: one language, two evaluation modes

One grammar, one parser (`src/library/lex/lex_parser`), and one lazy evaluator (`src/library/lex/lex_evaluator`) serve all of Lex. The evaluator runs in one of two closed evaluation modes (`lex_evaluator.Evaluation_Mode`):

| Property | Mode `console` | Mode `declaration` |
|---|---|---|
| Where it runs | The console process (`src/modules/system/console`) | The sandboxed evaluation process (`src/modules/system/declaration_eval`) |
| Evaluation strategy | Forces each line whole, left to right, including every `let` binding | Lazy thunk graph: forces only the requested field path and its dependencies |
| Effects and calls | Allowed: built-in commands, loaded exports, isolated calls, service calls, record streams | Refused at the border with `Effect_Refused` before arguments run |
| Input format | One line of up to 4096 bytes; supports top-level `name = expr` variable assignment | Multi-line `.lex` file up to 16 MiB; supports trailing commas; refuses top-level assignment |
| Authority | Acts for the principal of the console session | Zero authority: read-only input bundle, no writable store, no network, no root ring |
| Cross-file loading | Not performed directly; console commands evaluate lexicon stores through `declaration_eval` | `import("path.lex")` and `declaration(blake3:...)` read from the caller-supplied read-only bundle |

**Why one language has one meaning in both modes.** Every call forces its arguments from left to right before execution. In mode `console`, forcing the whole line guarantees that no side-effecting call is skipped because its result went unused. In mode `declaration`, effects are refused at the border, and pure sub-expressions stay lazy until needed. Pure expressions produce the exact same value in both modes.

**Text stops at the evaluator.** Neither the root service nor any system service reads Lex text. The sandboxed evaluation process accepts a validated read-only input bundle (`src/library/modus/contract/declaration_eval`) and returns either a canonical serialized typed value or a typed refusal record with its line, column, and failure kind.

## 2. Grammar and values

### Complete grammar

The parser reads `|>` and `_` directly into the compact 16-byte syntax tree without text rewriting.

```
line          = name "=" pipeline | pipeline
pipeline      = logical_or { "|>" stage }
stage         = name | name "(" [ arguments ] ")"
logical_or    = logical_and { "||" logical_and }
logical_and   = comparison { "&&" comparison }
comparison    = coalesce [ ("=" | "!=" | "<" | "<=" | ">" | ">=") coalesce ]
coalesce      = with_expr [ "??" coalesce ]
with_expr     = sum { "with" sum }
sum           = term { ("+" | "-" | "++") term }
term          = set { ("*" | "/" | "%") set }
set           = factor { "|" factor }
factor        = ("-" | "!") factor
              | "if" pipeline "then" pipeline "else" pipeline
              | "let" binding { "," binding } "in" pipeline
              | "match" pipeline "{" match_arm { "," match_arm } [ "," ] "}"
              | postfix
postfix       = primary { "." field_name }
primary       = integer [ unit_name ]
              | "true" | "false"
              | text
              | hash
              | "." name
              | name "(" [ arguments ] ")"
              | name record_lit
              | name
              | "(" [ param { "," param } ] ")" "=>" pipeline
              | "(" pipeline ")"
              | record_comp
              | record_lit
              | "[" [ pipeline { "," pipeline } [ "," ] ] "]"
param         = name [ ":" kind_annot ] [ "=" pipeline ] | record_pat
kind_annot    = kind_name | "Integer" "[" unit_name "]"
binding       = (name | record_pat) "=" pipeline
record_pat    = [ name "@" ] "{" [ pat_field { "," pat_field } [ "," ] ] [ "..." [ "," ] ] "}"
pat_field     = name [ ":" kind_annot ] [ "=" pipeline ]
record_lit    = "{" [ field_init { "," field_init } [ "," ] ] "}"
field_init    = field_path "=" pipeline | name
field_path    = name { "." name }
record_comp   = "{" "for" (name | record_pat) "in" pipeline [ "if" pipeline ] ":" coalesce "=" pipeline "}"
match_arm     = match_pat [ "if" pipeline ] "=>" pipeline
match_pat     = "_" | name | literal | "." name | match_rec_pat
match_rec_pat = [ name "@" ] "{" [ name [ "=" match_pat ] { "," name [ "=" match_pat ] } [ "," ] ] [ "..." [ "," ] ] "}"
arguments     = argument { "," argument }
argument      = [ name "=" ] (pipeline | "_")
              | condition
              | fact_name
              | field_names
condition     = name ("=" | "!=" | "<" | "<=" | ">" | ">=") pipeline
fact_name     = name "." name
field_names   = name { "," name }
hash          = "blake3:" 64 * lower_hex_digit
comment       = "//" { byte except line end }
```

Trailing commas inside `{ ... }` and `[ ... ]` and multi-line layouts apply in mode `declaration`.

### Names, reserved words, and comments

- **Names** start with an ASCII letter or `_`, followed by ASCII letters, digits, or `_`. Dotted names (`monitor.count`, `r.value`) select exports, services, record fields, or record streams.
- **Reserved words of Lex.** Ten words cannot name a variable, binding, parameter, field, or named argument: `_`, `let`, `in`, `with`, `if`, `then`, `else`, `true`, `false`, and `match`. Longer names that contain `_`, such as `sum_values`, stay valid names.
- **Line comments.** `//` outside a text starts a comment that runs to the end of the line. The scanner skips comments before parsing and before pipe rewriting, so `|>` or `(` inside a comment has no effect. Lex has no block comment.

### Values and their kinds

Every value of Lex carries one explicit kind (`lex_evaluator.Kind`).

| Kind | Literal or source | Rules and bounds |
|---|---|---|
| `Integer` | Decimal digits: `0`, `42`, `-7` | Signed 64-bit integer (`-9223372036854775808` to `9223372036854775807`). Overflow on `+`, `-`, `*`, or `/` is refused; no operation wraps. Minimum literal: `-9223372036854775807 - 1`. |
| `Boolean` | `true`, `false`, or comparison result | Used by `if ... then ... else ...` and `filter`. Integers never coerce to booleans. |
| `Text` | `"hello ${name}"` | Valid UTF-8 text between double quotes (per `src/md/data/text_encoding.md`, no control characters). Supports `\\`, `\"`, `\$`, `\u{XXXXXX}` (rejecting control characters, surrogates, and values above `0x10FFFF`), and `${expr}` interpolation (formatting `Text`, `Integer`, `Boolean`, `Hash`, and `Member`). |
| `Hash` | `blake3:<64 lowercase hex>` | Exact 32-byte BLAKE3 digest. Uppercase hex, wrong length, or invalid hex is refused as `Hash_Not_Valid`. |
| `Enum` / `Member` | `.french`, `.Verify`, or getter call | A member literal `.name` has no enum until its receiving parameter types it. Numbers are refused where an enum is required. |
| `Enum_Set` / `Flag_Set` | `.read \| .write`, or getter call | A flag set of members of one enum, with no order and no member twice. It has no enum until its receiving parameter `Enum_Set` types it. |
| `Record` / `Record_Literal` | `{ x = 0, width = 10 }` | Untyped until received by a typed parameter or `with`. Unknown fields, missing fields, and wrong field kinds are refused. |
| `List` | `[1, 2, 3]`, `[]` | Ordered values of any kind except `None`, `Stream`, and `Record_Input`. Stays inside the evaluation; never crosses an export border. |
| `Function` | `(x) => x * 2`, `() => 1` | Up to 12 parameters. Captures enclosing `let` bindings and parameters by thunk reference, never by eager copy. |
| `Table` | Built-in or export result | Homogeneous rows of one record description, passed between commands without text parsing. |
| `Handle` | Export or built-in result | Kernel capability handle with its object kind and rights. |
| `Bytes` | `bytes(memory, offset, count)` | Raw untyped bytes. Accepted by `Bytes` parameters; never stored in a console variable. |
| `Stream` / `Record_Input` | Typed name: `server.requests`, `server.orders` | Console mode only. A `Stream` wires on its first read and closes when the line ends. |
| `Module_Ref` | `module(blake3:...)` | Exact content-addressed module file in declarations: an object. |
| `Tree_Ref` | `here()`, `file_tree(blake3:...)` | A tree reference. `here()` names the source tree of the current lexicon. `file_tree` names the tree of one file. |
| `Recipe_Ref` | `recipe(module(blake3:...), args)` | Lazy build specification identified by its recipe hash. Forcing it does not run a build. |
| `Store_Ref` | `store("kernel", .Read \| .Write)` | Store grant specification inside the development field of a lexicon or a plan. |
| `Plan_Value` / `Lexicon_Value` | `plan { ... }`, `lexicon { ... }` | Tagged lazy record values passed to `plans` and `lexicons` services. In the console, a plan given to `plans.apply` or `plans.difference` becomes the rows of the plan, each value typed by the description of its owner ("A plan in the console"). |

### Integers with units

An integer literal followed on the same line by one of the nine `value_kinds.Integer_Unit` names carries that unit inside the value (`64 MiB`, `2048 pages`, `120 ms`):

- **Size units:** `bytes`, `KiB`, `MiB`, `pages` (4096 bytes), `blocks`.
- **Time units:** `ns`, `us`, `ms`, `s`.

Unit arithmetic enforces exact overflow-checked integer conversions with zero silent truncation:

- `+`, `-`, `=`, `!=`, `<`, `<=`, `>`, `>=` accept identical units or compatible units in the same exact family (byte sizes: `bytes`, `KiB`, `pages`, `MiB`; durations: `ns`, `us`, `ms`, `s`), converting to the finer unit (`1 MiB + 512 KiB` gives `1536 KiB`, `1 s - 250 ms` gives `750 ms`). `blocks` is compatible only with `blocks`. Incompatible units (`64 MiB + 1`, `1 MiB + 1 ms`, `1 pages + 1 blocks`) refuse with `Unit_Mismatch`.
- `*` accepts `(unit * scalar)` and `(scalar * unit)` preserving the unit, and refuses `(unit * unit)`.
- `/` accepts `(unit / scalar)` preserving the unit and `(unit / compatible_unit)` producing a dimensionless `Integer`, and refuses `(scalar / unit)`.
- `%` accepts `(unit % scalar)` and `(unit % compatible_unit)` in the finer unit, and refuses `(scalar % unit)`.
- Unary `-` preserves the unit. String interpolation (`"${64 MiB}"`) and console output append the unit text. Export, console command, and plan borders convert compatible units exactly (refusing non-exact or incompatible units) while continuing to accept plain dimensionless integers. Canonical declaration output encodes unit integers under `Value_Tag.Integer_Unit`.

### Operators, `with`, `let`, and `if`

- **Arithmetic:** `+`, `-`, `*`, `/`, `%` operate on `Integer` values with standard precedence. Unary `-` negates an `Integer`. Division or remainder by `0` fails with `Division_By_Zero`. Dividing `-9223372036854775808` by `-1` fails with `Overflow`; its remainder `%` is `0`.
- **Addition on non-integers:** `+` joins two `Text` values (`"a" + "b"` gives `"ab"`). In mode `console`, `+` concatenates two `Table` values that share one equal record description (used to join wiring lists).
- **Comparisons:** `=`, `!=`, `<`, `<=`, `>`, `>=` return a `Boolean`. Equality (`=` and `!=`) compares `Integer`, `Boolean`, `Text`, `Hash`, and `Member` values of matching kinds. Ordering (`<`, `<=`, `>`, `>=`) compares `Integer` and `Text` (lexicographic byte order).
- **Boolean logic:** `&&`, `||`, and `!` operate strictly on `Boolean` values (non-booleans are refused). `&&` and `||` short-circuit: the right operand is never evaluated when the left determines the result.
- **List concatenation:** `++` concatenates two `List` values (`[1, 2] ++ [3, 4]` gives `[1, 2, 3, 4]`) and refuses non-list operands.
- **Flag sets:** `|` joins members of one enum into a flag set: `.read | .write`. It binds before any other binary operator. The set has no order and no member twice: `.read | .write = .write | .read` is `true`, and `.read | .read` is refused (`Set_Member_Twice`). Its receiver types it: a parameter `Enum_Set` takes a set, and one member alone is a set of one. A set given to an `Enum` parameter (`Not_A_Flag_Set`), members of two enums (`Set_Enums_Differ`) and an operand that is no member (`Set_Operand_Kind`) are refused. `.read || .write` is refused: `||` takes `Boolean` values. A set that nothing types is refused as a member is (`Member_No_Type`), and a set crosses no border of a declaration but as the rights of `store` ([`src/md/features/flag_sets.md`](../src/md/features/flag_sets.md)).
- **Conditionals:** `if condition then first else second` forces `condition`, refuses any non-`Boolean` result (`Condition_Not_Boolean`), and forces only the chosen branch.
- **Bindings and record destructuring (`let ... in ...`, function parameters):**
  ```lex
  let
    width = 6,
    { host, port = 8080, ... } = config,
    r @ { a, b } = pair,
    area_fn = ({ w, h = width }) => w * h
  in
    area_fn({ w = width })
  ```
  Bindings can reference earlier or later bindings in the same `let`. Record destructuring is strict by default (extra fields are refused unless `...` appears), forces only referenced fields on lazy records, and evaluates default expressions only when the field is absent.
- **Record composition (`with`, `extend`, `merge_deep`), punning, and comprehensions:**
  - `base with override` is strictly override-only in both modes: every field of `override` must already exist in `base`'s shape (checked eagerly without forcing field values), catching typos immediately. The right-hand record literal of `with` accepts nested dotted paths (`plan with { values.display.font = .spleen, values.net.port = 8080 }`), checking every intermediate path segment strictly, keeping sibling fields and leaf overrides lazy, and preserving `Plan_Value` and `Lexicon_Value` tags. Dotted field paths outside `with` and overlapping paths in one literal are refused.
  - Record literals and `with` overrides support field shorthand punning: `{ host, port, src = here() }` is shorthand for `{ host = host, port = port, src = here() }`.
  - `{ for pat in list [if cond]: key = val }` builds a canonical sorted record in one pass with lazy values in mode `declaration`, supporting variable and record destructuring patterns and refusing non-list iterables, non-text or invalid field names, and duplicate keys.
  - `extend(a, b)` performs shallow lazy field addition and override without forcing field values.
  - `merge_deep(a, b)` performs recursive lazy merging of nested records (depth- and step-bounded).
- **Pattern matching (`match`):**
  ```lex
  match cfg {
    { mode = .Verify, net = { port = p }, ... } if p > 1024 => p,
    { mode = .Fast, ... } => 80,
    _ => 8080,
  }
  ```
  `match` matches literals (including negative integers and unit literals), enum members, nested record patterns (with optional `r @` and `...`), variable bindings, `_` wildcards, and optional `Boolean` guards. Uninspected record fields stay lazy, arms in tail position keep O(1) tail-call optimization, and an unmatched value refuses with `No_Matching_Arm`.
- **Safe field fallback (`??`):** `cfg.net.port ?? fallback.port ?? 8080` is right-associative and introduces no `null` value. The right-hand side evaluates lazily only when a field along the left selection chain is absent. Non-record bases, non-record intermediates, non-field-access left operands, and runtime errors inside present fields are refused rather than masked.
- **Optional parameter kind annotations and defaults:** Function parameters (`(src: Tree_Ref, size: Integer[MiB], opt: Enum = .Speed) => ...`) and record destructuring fields (`({ src: Tree_Ref, opt: Enum = .Speed }) => ...`) accept optional `: Kind` (with `[Unit]` on `Integer`) and `= default_expr`. Annotated parameters are checked eagerly at call and destructuring borders (`Integer[Unit]` requires a compatible exact unit and refuses bare dimensionless integers), and omitted positional or named parameters with defaults evaluate their default expression cleanly.
- **Call on a record literal:** `name { ... }` is exact syntax sugar for `name({ ... })`. Both `plan { ... }` and `lexicon { ... }` use this form.
- **Named arguments:** `grow(r, by = 2)` passes arguments by parameter name. Once a named argument appears, every remaining argument in that call must be named. Optional enum parameters can be left out (`settings.set(font = .spleen)`).

## 3. The pipe operator and transforms

### The pipe operator `|>` and placeholder `_`

The pipe operator `|>` passes the value on its left into the call on its right. It has the lowest precedence and binds left to right.

```lex
a |> f          // rewrites to: f(a)
a |> f()        // rewrites to: f(a)
a |> f(b, c)    // rewrites to: f(a, b, c)
a |> f(b, _)    // rewrites to: f(b, a)
a |> f(by = _)  // rewrites to: f(by = a)
```

**Native parsing.** The parser parses `|>` and `_` directly into `Pipe` and `Placeholder` AST nodes with zero source rewriting and no stage limit, preserving exact original byte spans for diagnostics. In `g() |> f(h(), _)`, argument 1 (`h()`) forces before argument 2 (`g()`).

**Refusals before any call runs:**
- `|` alone joins a flag set ("Operators"); `|>` is the pipe and `||` the logical OR, also with no space: `a|>f` is a pipe and `a|b` a set. A `|` with no left operand is refused (`Lone_Bar`).
- Missing left operand (`|> f`), missing right stage (`a |>`), or non-call right stage (`a |> 12`).
- `_` used as part of a larger expression (`a |> f(_ + 1)`), repeated twice in one call (`a |> f(_, _)`), placed inside a nested call (`a |> f(g(_))`), or used without a preceding `|>`.

### Built-in pure standard functions

Twenty-six pure functions are built into the evaluator (`lex_evaluator`), collision-free with console commands, so they work identically in mode `console` and mode `declaration`:

```lex
map([1, 2, 3], (x) => x * 2)                                // [2, 4, 6]
filter([1, 2, 3, 4], (x) => x % 2 = 0)                      // [2, 4]
[1, 2, 3, 4] |> fold(0, (acc, x) => acc + x)                // 10
zip([10, 20], [1, 2]) |> map(({ first, second }) => first + second) // [11, 22]
len("café")                                                 // 4 (UTF-8 code points)
at([10, 20, 30], 1)                                         // 20
slice([10, 20, 30, 40], 1, 3)                               // [20, 30]
any([1, 2, 3], (x) => x > 2)                                // true (short-circuit)
all([2, 4, 6], (x) => x % 2 = 0)                            // true (short-circuit)
flat_map([1, 2], (x) => [x, x * 10])                        // [1, 10, 2, 20]
unique([1, 2, 1, 3])                                        // [1, 2, 3]
sort_by(["c", "a", "b"], (s) => s)                          // ["a", "b", "c"]
from_entries([{ name = "a", value = 1 }])                   // { a = 1 }
split("a,b,c", ",") |> join_text("-")                       // "a-b-c"
replace_text("foo bar foo", "foo", "baz")                   // "baz bar baz"
fields({ b = 2, a = 1 })                                    // ["a", "b"] (non-forcing)
has({ a = 1 }, "a")                                         // true (non-forcing)
extend({ a = 1 }, { b = 2 })                                // { a = 1, b = 2 } (lazy)
merge_deep({ net = { port = 80 } }, { net = { host = "h" } })
assert(port > 0, "port must be positive", port)
trace("resolved port", port)
```

- `map(list, fn)` applies a 1-parameter function to each item in order.
- `filter(list, predicate)` keeps items where the 1-parameter `Boolean` predicate returns `true`.
- `fold(list, init, fn)` runs an iterative left fold `fn(acc, item)` in O(1) stack space.
- `zip(left, right)` pairs elements as `{ first = left[i], second = right[i] }` up to the shorter length.
- `len(x)` returns the item count of a `List`, or the UTF-8 Unicode codepoint count of a `Text` (distinct from console `length`, which counts UTF-8 bytes).
- `at(list, index)` returns the 0-based element, refusing negative, out-of-bounds, or unit indices.
- `slice(list, start, end)` returns the zero-copy sub-list `[start, end)`, refusing negative, inverted, out-of-bounds, or unit indices.
- `any(list, pred)` and `all(list, pred)` short-circuit over a flat VM frame and require `Boolean` predicate results.
- `flat_map(list, fn)` maps each item to a `List` and flattens the results in one pass.
- `unique(list)` deduplicates scalar values in first-seen order with step-charged equality.
- `sort_by(list, key_fn)` performs a stable ascending merge sort over `Integer` (unit-compatible) or `Text` keys.
- `from_entries(list)` builds one sorted `Record` from `[{ name = Text, value = any }, ...]`, keeping values lazy in mode `declaration` and refusing duplicate or non-identifier names.
- `split(text, sep)` splits `Text` by non-empty `sep`; `join_text(list, sep)` joins a `List` of `Text` with `sep`.
- `starts_with(text, prefix)`, `ends_with(text, suffix)`, and `contains(text, needle)` test substring matches on `Text`.
- `replace_text(text, old, new)` replaces every non-overlapping occurrence of non-empty `old` with `new` (named `replace_text` to stay distinct from console command `replace(module, by)`).
- `fields(rec)` returns the record's field names in canonical ascending UTF-8 order without forcing field values.
- `values(rec)` forces and returns the record's field values in canonical ascending UTF-8 key order.
- `has(rec, name)` checks whether `name` exists in `rec`'s shape without forcing any field.
- `extend(a, b)` lazily adds and overrides fields from `b` onto `a` without forcing values.
- `merge_deep(a, b)` recursively merges nested records lazily within `MERGE_DEEP_DEPTH_LIMIT` (64 levels) and step bounds.
- `assert(cond, msg, value)` checks `Boolean` `cond`; on `false` forces `Text` `msg` and refuses with `Assertion_Failed`; on `true` skips `msg` and evaluates `value` in tail position.
- `trace(msg, value)` appends `Text` `msg` to a caller-supplied bounded `Trace_Log` (zero ambient I/O, zero effect on canonical output) and evaluates `value` in tail position.

### Table transforms: `where`, `sort`, and friends

Tables are the data unit that crosses module and service borders. Eight built-in console commands transform any `Table` using its record description:

| Command | Result | Example |
|---|---|---|
| `where(table, field op value)` | Rows matching a typed condition | `processes() \|> where(threads > 1)` |
| `sort(table, field)` | Stable ascending sort on `field` | `processes() \|> sort("name")` |
| `columns(table, f1, f2)` | Rows projected to chosen fields | `processes() \|> columns(name, slot, resident)` |
| `join(left, right, field)` | Inner join on equal `field` values | `join(a, b, "hash")` |
| `first(table, count)` | At most `count` leading rows | `log.records(0) \|> first(10)` |
| `skip(table, count)` | Rows after the first `count` | `processes() \|> skip(2)` |
| `rows(table)` | Row count as `Integer` | `processes() \|> rows` |
| `row(table, number)` | One `Record` by 1-based index | `processes() \|> row(1)` |

**Why `where` takes a condition instead of a function.** A condition (`status >= 500`, `level = Warning`) is a typed `output.Condition_Terms` record (96 bytes), never executable code. The root service checks it against the writer's record description and hands the resolved `output.Writer_Condition` page directly to the writer of a record output so non-matching records never enter the ring.

## 4. Plans, recipes, and lexicons

Declarations describe a whole system, session, or lexicon as one lazy value in a `.lex` file. Evaluating a declaration never performs I/O, never accesses the network, and never changes a running process.

### Declaration primitives

| Form | Meaning in mode `declaration` |
|---|---|
| `module(blake3:...)` | Exact content-addressed module reference |
| `file_tree(blake3:...)` | Pass the nonzero BLAKE3 hash of the file bytes. The result names the same tree as `recipes.fetch_file`: one object named `source`. Use it as a recipe input. It never reads a store or the network and cannot declare an input source. |
| `declaration(here())`, `declaration(blake3:...)` | The lexicon of a tree, its `lexicon.lex`, from the tree source of the evaluation: its value is the outputs of the lexicon. A module file or a text is refused, and a tree that the tree source does not hold stops with `Tree_Absent` |
| `import("path.lex")` | Loads a relative `.lex` file inside the tree of the declaration whose text holds the call; refuses `..`, leading `/`, `\\`, and non-`.lex` paths |
| `recipe(module(blake3:...), args)`, `recipe(r.module, args)` | Lazy build value. The builder is a module file, or the output entry of a recipe; a bare hash is refused. Each field of `args` that is a tree reference, a module file or an output entry is an input under its name; the other fields are the arguments; an integer `source_date` of 0 or more is the date of the recipe. Its `recipe_hash` binds the builder, the output kind (a tree), the date, the inputs sorted by name, and the argument record. A bare hash, a tree, a module file or an output entry below the first level, and a `source_date` that is not such an integer are refused with `Recipe_Refused` and the words of the refusal |
| `r.module` | The output entry `module` of the recipe `r`: the recipe hash and the entry name, never the result. A recipe takes it as an input; the service `recipes` realises `r` before the build and gives the builder the file of that entry |
| `module_build({ module = subtree(…), … })` | The recipe of one module of modus, whose builder is the module build: a machine takes it by substitution, as the lexicon of modus gives it (`src/md/features/module_descriptions.md`) |
| `subtree(tree, "src/library")` | The folder at a path of a tree, by its tree hash. A path that the tree does not have is refused with `Import_Not_Found`, a file with `Type_Error` |
| `entries(tree)` | The names of the entries of a folder, in the byte order of the names |
| `field(record, name)` | The field of a record whose name is a Text; an absent name is refused with `Field_Unknown` |
| `x with { inputs.modus = declaration(…) }` | An input override of the declaration reference `x`: the lexicon of the same tree, whose input `modus` is the given declaration value. An input that `x` does not have is refused with `Field_Unknown`; the shallow `with { inputs = { … } }` is refused. A plain record cannot replace a declaration, even when you return the whole reference |
| `lib = github("a/b", branch = "main") with { inputs.modus = modus }` | Pin `lib` in the parent. When Lex reads `lib`, it checks that `lib` declares `modus` and uses the parent’s declaration instead of the child’s pin. |
| `lib = github("a/b") with { inputs.modus = github("a/new", branch = "main") }` | In the parent's `pins.lex`, put the replacement pin at `lib.inputs.modus`. Give it the address, branch, commit and tree of the replacement. Lex never substitutes the old pin from `lib`. |
| `lib with { inputs.gt.inputs.modus = modus }` | Replace `modus` inside `gt`. Each step must name a declared input. A declaration value needs no additional pin. |
| `plan { ... }` | Tagged plan record consumed by the `plans` service |
| `lexicon { ... }` | Tagged lexicon record with `source`, `inputs`, `outputs`, and `development` |
| `github("owner/repository", branch = …)`, `git("https://…", …)`, `archive("https://…", provenance = .Source)`, `github_release("owner/repository", tag = …, file = …, provenance = .Native_Code)` | An input source: the record of its kind and its arguments. A call with more than one of `branch`, `tag`, `commit` and `newest_tag` is refused. The evaluation reaches no network: the pin of the input gives its tree |
| `here()` | A tree reference (`Tree_Ref`): the tree of the declaration whose text holds the call |
| `store(name, .Read \| .Write)` | Store access grant declared in the development field of a lexicon or a plan |

### Writing a lexicon (`lexicon.lex`) and its pins (`pins.lex`)

A lexicon tree contains `lexicon.lex`, `pins.lex`, and its source files. Its content-addressed tree hash covers both `.lex` files, so any machine with the same tree hash evaluates identical hashes.

```lex
// lexicon.lex
lexicon {
  source = here(),
  inputs = {
    modus = github("sachahjkl/modus", newest_tag = "v{version}"),
    gt    = github("sachahjkl/gui_toolkit", branch = "main"),
    tool  = git("https://example.org/tool", branch = "main"),
  },
  outputs = {
    default = gt.window_app(here()),
    tools   = modus.catalog.c.module(here(), "tools/main.c"),
  },
  development = {
    modules = [module(blake3:2222222222222222222222222222222222222222222222222222222222222222)],
    stores  = [store("kernel", .Read | .Write)],
  },
}
```

### A Formula module from an editable tree

In a lexicon with a pinned `modus` input, set `outputs.default` to this recipe:

```lex
modus.catalog.formula.module(here(), {
  name = "counter",
  form = .Callable,
  about = "Counts items in a list.",
})
```

Put the Formula files for `#module counter` beside `lexicon.lex`. The first argument selects the source tree. The second gives the module description. The catalog supplies the debug build settings and the toolchain trees. An edit changes the recipe hash.

On an image with the matching Formula builder, catalog inputs, declaration evaluator and module store, run `lexicons.install("counter")`. This builds the recipe and delivers its `module` entry. Installation does not start a process.

### Build and run a process offline

Run `modustool build desktop`. Boot the resulting desktop with a fresh data disk.
The desktop contains the compiler, source catalog and development tools.
For the full desktop assembly test, `modustool machine development` boots the same volume with a larger data disk.
The image pairs the recipe of each installed module with its file hash. Use `catalog.modules` for debug images and `catalog.release_modules` for release images. The two sets of recipes have different hashes.
Replace `HASH` with the catalog hash that the command prints.
In the desktop console, enter each line separately:

```lex
connect("storage")
connect("module_files")
storage.write(0,"lexicon.lex","let modus = declaration(blake3:HASH) in lexicon { outputs = { default = modus.catalog.formula.module(here(), { name = \"counter\", form = .Process, about = \"Reports a count.\" }) } }")
storage.write(0,"main.fm","#module counter; #import \"modus:system\"; @(export, link_name = \"entry\") entry :: proc \"c\" (ctx: ^system.Context) -> ! { system.log(.Info, \"count one\"); system.stop(.Done); }")
built = recipes.build_lexicon("console","build_only")
built
start_from_disk("counter",recipes.deliver_module(built.output,"module","counter"))
```

Check the system log for `[counter] count one`.
Change `one` to `two` in the line that writes `main.fm`.
Repeat that line and the last three lines.
Check that the output hash changes and the log shows `[counter] count two`.

### Build the minimal boot image offline

In a debug desktop, replace `HASH` with the catalog hash from `modustool build desktop`.
For a release desktop, select `release_boot_run` instead of `boot_run`.

```lex
connect("storage")
storage.write(0,"lexicon.lex","let modus = declaration(blake3:HASH) in lexicon { outputs = { default = modus.catalog.boot_run } }")
recipes.build_lexicon("console","build_only")
```

The output tree contains `boot.image` and `system_description`.
The image contains `root` and `math` in the order from `images.lex`.
The description covers those files and the kernel. The assembly recipe has no signing key.
Use `modustool boot-run` to test the signed image.

### Assemble the desktop offline

Run `modustool machine development --release`.
The release desktop calls `catalog.release_desktop_image(builder, inputs)`.
The debug desktop calls `catalog.desktop_image(builder, inputs)`.
Pass the Formula builder as a module reference.
Each resource has an input identifier, an image path and a reference to its bytes.
The recipe uses the identifier for the input and preserves the path in the image.
For example, the path `freedoom/LICENSE` keeps its slash.

The test checks the output tree and both files against the host selection.
The unsigned payload excludes the source catalog that contains its recipe.
The host adds the catalog, input hashes and kernel file before signing.
The assembly process receives no signing key.


The serial console selections are `catalog.console` and `catalog.release_console`.
The desktop selections are `catalog.desktop` and `catalog.release_desktop`.
The installer uses `catalog.installer` or `catalog.release_installer` to boot and write the desktop.
The browser uses `catalog.browser_desktop` and `catalog.browser_console`.
For release builds, it uses `catalog.release_browser_desktop` and `catalog.release_browser_console`.
Each selection resolves the kernel and the ordered module names to the
`module` entries of the matching recipes. Its `resources` function takes
the available file names. It returns the signing order from `images.lex`.
The host supplies the encoded resources and signs the image.
See [Build the desktop image](TOOLS.md#build-the-desktop-image).

### Open a development console

In a debug desktop, replace `HASH` with the catalog hash printed by `modustool build desktop`.
For a release image, use `catalog.release_modules` instead of `catalog.modules`.

```lex
connect("storage")
storage.write(0,"lexicon.lex","let modules = declaration(blake3:HASH).catalog.modules in lexicon { source = here(), about = \"Try integer commands.\", license = \"MIT\", development = { modules = [modules.host.module, modules.math.module] } }")
lexicons.load_store("console")
lexicons.enter("console")
```

`load_store` reads the whole declaration and returns the number of pins.
`enter` opens another terminal. It resolves the module entries from the installed image without a network connection.
The child uses `host` to run the declared commands in isolation.

In the child, run `math.power(7, 5)`. The result is `16807`.
Run `exit()` to close the terminal and return to the parent.
In the parent, run `lexicons.active_console_count()`. After the only child exits, the count is zero.

To read the parent's private store, add `stores = [store("console", .Read)]` beside `modules` in the development record.
In a quoted console string, escape each inner quote as `\"`.
Load the declaration again. Enter the child and run `storage.read(0,"lexicon.lex")`.
The child can read the files of the console store. It cannot change them or open another store.
If the parent loses its store connection, the child stops.

This path accepts installed modules. It refuses missing entries and duplicate files.
The child cannot start a process by name, connect to a service, or read the parent's command history.

### Open a nested console

In a development console, run `lexicons.enter("console")` again.
The new terminal starts with its own variables.
Only the modules and store rights in the loaded declaration pass to it.
If the declaration omits the store, the new console has no storage commands.

To request write access, switch to the original terminal.
Change the store entry to `store("console", .Read | .Write)`.
Run `lexicons.load_store("console")`.
Return to the read-only console. Run `lexicons.enter("console")`.

The trusted display lists the added rights. Press Escape to refuse.
To grant them for this child, select **Allow once**. Press Enter.
The parent stays read-only. Another private store remains inaccessible.
If you close the parent, all its descendants stop.
If you revoke the original store connection, the consoles that depend on it stop.

### Lexicon names and inputs

The names of a lexicon (`src/md/features/lexicon_inputs.md`, "The names of a lexicon"):

- **The name of an input** gives the value of the input: the lexicon that its pin names, whose value is its outputs. `gt.window_app` reads the output `window_app` of the lexicon of the pin of `gt`; `gt.outputs` is refused with `Outputs_Read`.
- **`inputs`** gives the record of the input values; `inputs.gt` and `gt` are one value. `gt.inputs` gives the input values of `gt`, and `gt.source` its tree.
- **The reserved names.** An input named as a name of the evaluation (`github`, `here`, `declaration`, `import`, `lexicon`, …) or `inputs` is refused with `Input_Name_Reserved`; an output named `inputs`, `source` or `outputs` with `Output_Name_Reserved`.
- **`catalog` is no name of a declaration.** It is the catalog of the machine, which only the console reads. A lexicon reads the catalog of its input `modus`: `modus.catalog`, the output of the lexicon of modus. `modus.catalog.modules.console` is the module recipe of the console, and `modus.catalog.modules.console.module` its module file; `modus.catalog.c.module(here(), "main.c")` is the recipe of a C module.
- **The lexicons of this repository** pin a release of modus, and evaluate in the repository through the output `lexicons` of `lexicon.lex` at its root, which gives them the lexicon of the tree of this source as `modus`: `modustool lex eval lexicon.lex outputs.lexicons.collatz.default`.
- **Only what is read is reached.** `gt.window_app` reads the pin and the tree of `gt`, never those of `tool`. An input with no pin is refused with `Input_Not_Pinned`, and a pin with no input with `Pin_Not_Declared`.

`pins.lex` lives beside `lexicon.lex` and holds the pins in one canonical form: one pin for each input, in the byte order of the names, one field for each line, in the byte order of the field names. `lexicons.update` and `modustool pins update` write it; a hand-edited hash still fails against the tree that a fetch reads.

```lex
// pins.lex (written by lexicons.update)
{
  gt = {
    address = "https://github.com/sachahjkl/gui_toolkit",
    commit = "a2fced8cfaca4c44b980fabed8702575b2a9558e",
    tree = blake3:1111111111111111111111111111111111111111111111111111111111111111,
  },
  tool = {
    address = "https://example.org/tool",
    branch = "main",
    commit = "6e8a012f30289ebcf888dd6f41e99ace06f3b84e",
    tree = blake3:3333333333333333333333333333333333333333333333333333333333333333,
  },
}
```

- **A git pin** has `address`, `commit` and `tree`. It can also have `branch` for a branch, `tag` for an exact tag, `version` for `newest_tag`, `signature` for a signed input and `nix_archive_hash` on the host tier.
- **An archive pin** has exactly three fields. The `address` must match the HTTPS address in the declaration. The BLAKE3 hashes `bytes` and `tree` identify the downloaded archive and the unpacked tree, respectively.
- **A GitHub release file** uses the same archive pin. For example, use `github_release("owner/repo", tag = "v1+2", file = "tools.tar.gz", provenance = .Native_Code)`. Give a Git tag, one file name and explicit provenance. Use the original names without URL escaping. Lex encodes the tag and file separately. The example pins `https://github.com/owner/repo/releases/download/v1%2B2/tools.tar.gz`. A redirect never replaces this address. Use a tar archive, optionally compressed with gzip. Lex checks the input when you use it. Only an update or a build with a missing tree needs the download.

For a repository root, declare `git("https://source.test/project", branch = "main")`
or `github("owner/project", tag = "v1.2")`. Both accept a branch or a tag.
Grant the source host in the plan. Run `lexicons.update(name, input)` to save
the commit and tree together. For an annotated tag, the pin names the commit.
The address, reference kind and name must match the declaration.
A build uses the saved commit even if the branch or tag moves.
  For an existing download, run [the local archive check](TOOLS.md#check-a-local-archive).
- **A lexicon with no input** has the pins `{}`.
- **The shared reader.** The host tool and the service give the Lex evaluation to `modus:contract/lexicon_pins`. A refusal names the line and column of the text or the pin and field.
- **The host build.** The Nix reader and `modustool pins check` accept only GitHub git pins. A branch or tag also needs a pinned commit. An archive at the same address cannot replace it.

### Applying plans, building recipes, and managing lexicons

Three separated services hold least authority (`src/library/modus/contract/plans_recipes`). Built-in console commands connect to their service when needed; lower-level service exports are available after `connect("plans")`, `connect("recipes")`, or `connect("lexicons")`:

- **Plans (`plans` service):**
  - Console commands:
    - `plans.apply(name, p)` (with an optional third `Plan_Expected` record, defaulting to `{}`) validates a `plan { ... }` value or `Plan_Entry_Row` table, shows the root-computed difference on the trusted display, waits for principal consent, commits generation `N + 1`, and returns the committed `Plan_Generation_Row` table (`standing = Current`).
    - `plans.rollback()` and `plans.rollback(n)` display the difference back to the previous or numbered generation on the trusted display, wait for principal consent, select that generation without writing a new record, and return the `Plan_Generation_Row` table.
  - Service exports (after `connect("plans")`):
    - `plans.difference(rows)` asks the root service for the grant, role, module, and store difference against the current applied plan.
    - `plans.generations()`, `plans.current_generation()`, `plans.status()`, and `plans.diff_count()` inspect applied plan history.
    - Programmatic clients use the two-step exports `apply`/`apply_poll` and `rollback`/`rollback_to`/`rollback_poll`.
- **Recipes (`recipes` service):**
  - Console commands:
    - `recipes.ingest_tree(store)` freezes a principal store into canonical content-addressed objects inside `recipes` and returns its 64-hex BLAKE3 tree hash for `here()`.
    - `recipes.build_lexicon(lexicon)` (or `recipes.build_lexicon(lexicon, mode)`) ingests a lexicon store, evaluates `lexicon.lex` `outputs.default` in a zero-grant `declaration_eval` call host, registers the recipe, and builds or substitutes it, returning a `Lexicon_Build` record (`outcome`, `recipe`, `output`). Optional `mode` text is `"prefer_cache"` (default), `"build_only"`, `"cache_only"`, or `"verify"` (builds locally and compares byte-for-byte with a signed cache realisation, refusing when no signed realisation exists).
    - The console grows the declaration bundle table within its memory budget. The call host needs room for a private copy of the bundle and the evaluation workspace.
    - `recipes.provenance(recipe_hash)` queries `recipes.realisations()` for a 64-hex recipe hash and returns a `Provenance` record (`origin`, `output`, `signer`).
    - `recipes.deliver_module(output_hash, entry, nickname)` reads a verified built or cached module from `recipes` (direct blob when `entry` is `""`, or a named entry of a tree output such as `"module"`), validates its module format, and stores it in `module_files` under `nickname`.
    - `recipes.collect_garbage()` runs mark-and-sweep garbage collection over `recipes`'s private store.
    - `recipes.publisher_key()` returns the caller principal's 64-hex Ed25519 cache publisher public key (generating and persisting a private seed inside `recipes` when absent, without ever exposing the seed).
    - `recipes.configure_publisher(seed_hex)` sets the caller principal's Ed25519 cache publisher key from a 64-hex non-zero seed inside `recipes` and returns only the 64-hex public key.
    - `recipes.publish(recipe_hash)` verifies and uploads a locally realised recipe's output closure bottom-up over QUIC and then uploads its signed `Realisation_Record` to the caller principal's configured object cache, returning a `Publish_Result` record (`recipe`, `output`, `signer`, `objects_uploaded`, `objects_skipped`, `bytes_uploaded`).
  - Service exports (after `connect("recipes")`): `register`, `register_evaluation`, `build`, `build_stored`, `build_cancel`, `build_c`, `put`, `put_memory`, `read_output`, `cache_lookup`, `builds`, `realisations`, `configure_cache`, `status`, `build_count`, and `cache_hits`.
  - Sandboxed builders receive read-only inputs, an empty output store, a frozen date, a deterministic seed equal to `recipe_hash`, zero network access, and no root ring.
- **Lexicons (`lexicons` service):**
  - Console commands:
    - `lexicons.install(lexicon)` (or `lexicons.install(lexicon, mode)`) ingests the lexicon store, evaluates and builds `outputs.default`, validates and delivers the module into `module_files` under `lexicon`, and returns a `Lexicon_Install` record (`outcome`, `origin`, `signer`, `recipe`, `output`, `module`).
    - `build(lexicon, file)` and `run(lexicon)` (or `run(lexicon, entry)`) compile a C source in a lexicon store via `recipes.build_c`, store its module in `module_files`, and run its exported entry in a zero-grant call host.
    - `exit()` leaves a child lexicon console and returns control to the parent console.
  - Service exports (after `connect("lexicons")`):
    - `lexicons.new(name)` creates a lexicon with its own store (Read and Write).
    - `lexicons.load(tree_name, lexicon_evaluation, pins_evaluation)` loads a lexicon from canonical `declaration_eval` outputs.
    - `lexicons.pins(name)` lists the pinned inputs of a loaded lexicon. Each row gives the name, `tree_hash` and `source_kind`. For `Git`, read `commit`. For `Archive`, read `archive_hash`, the BLAKE3 hash of the downloaded bytes.
    - `lexicons.inputs(name)` gives the same pin fields with provenance and license. It also returns the lexicon metadata and output descriptions.
    - `lexicons.search(name, words)` returns matching outputs of a loaded lexicon. Each word must match. Deprecated outputs come last.
      Rows with the same `rank` describe one output. In `part` order, join the path and description pieces without separators. Collect the nonempty subjects and keywords.
      To resume, set `offset` to the number of rows already read. For example, `lexicons.search("hello", "bitmap", offset = 1)` skips the first row.
    - `lexicons.update(name, input)` creates or refreshes an archive, branch or tag pin. It returns `Pin_Resolution` with the saved pin and the counts `submodules` and `lfs_pointers`. Both counts are zero for an archive. A refusal leaves the stored pins unchanged.
      Before downloading, the service checks every nested pin against the source overrides in the loaded declaration. It checks again before saving. If a path is missing or unused, correct the declaration or its pins and reload them.
    - `recipes.build_lexicon(name)` fetches a missing archive or Git repository only when the root lexicon uses that input. It verifies the pin without changing it.
    - `lexicons.set_tree(name, input, target)` updates the tree hash of a Git pin without a declared or pinned branch or tag. It returns the changed line, update summary and new canonical `pins.lex` bytes. If nested paths do not match, or the pin tracks an archive, branch or tag, it returns `Pins_Refused` and leaves the stored pin intact.
    - `lexicons.build_recipe(name)` returns the `Recipe_Head` and `Recipe_Input_Row` table for a loaded lexicon's pinned inputs.
    - `lexicons.status()` and `lexicons.active_console_count()` inspect service counters.

## 5. Record stream short forms and the body region

Record outputs (`server.requests`, `server.log`) and record inputs (`server.orders`, `collector.sources`, `merge.sources`) connect processes through typed output rings (`src/library/modus/contract/output`). The general form composes rows with `wire(from, to)` and `+`, then passes the list to `start(module, list)` so the root service creates every ring before the child's first instruction.

### Short forms for frequent stream tasks

Three built-in console commands expand into validated wiring lists (`src/modules/system/console/tables.fm`) with zero special paths in the root service, and `collector` exports chain verification after `connect("collector")`:

| Short form | Expansion or action | Refused inputs |
|---|---|---|
| `audit("server")` | One wiring row that sends the service's log output to `collector.in` | Empty or invalid module name, `"collector"` self-audit |
| `keep(stream)` | One wiring row from `stream` (preserving its `where` condition) to `collector.in` | Non-stream argument, `"collector"` self-keep, generic or missing output |
| `merge(a, b)` | Wiring rows sending two compatible record streams `a` and `b` through `merge` | Self-merge (`merge` as source), duplicate source, mismatched record types |
| `collector.verify_chain()` | Verifies the BLAKE3 hash chain of `collector`'s act records | Refused in mode `declaration` with `Effect_Refused` |
| `collector.space_verify(space)` | Verifies the BLAKE3 segment hash chain of numbered `Audit` space `space` | Unknown space or non-`Audit` space |

Composing wired starts and stream verification:

```lex
start("server", audit("server") + wire(shop.orders, server.orders))
start("server", keep(server.requests |> where(status >= 500)))
merge(alpha.requests, beta.requests)
collector.verify_chain()
```

### Large payloads: the body region

An output ring compartment holds records up to 256 bytes. A record output whose records carry larger payloads uses a **body region** (`src/library/modus/contract/output/body_region.fm`): a ring-buffered shared memory object owned by the writer and mapped read-only by readers.

- **`Body_Region_Header` (64 bytes at offset 0):** carries two zero words (no format header: the region is shared memory inside one image), power-of-two alignment (`8 ..= 64`), `data_capacity`, monotonic wrap `generation` (from `1`), `write_offset`, `previous_wrap_offset`, `next_serial`, `total_written`, and zeroed reserved words.
- **`Body_Reference` (16 bytes inside a record):** carries aligned `offset`, exact byte `length`, `generation`, and `serial`.
- **Contiguous wrap without splitting:** when a payload does not fit between `write_offset` and `data_capacity`, `body_region_write` records `previous_wrap_offset = write_offset`, increments `generation`, resets `write_offset` to `0`, copies the payload, and zeroes alignment padding bytes. At `generation == max(u32)`, wrapping fails closed with `Generation_Exhausted`.
- **Single-copy border check:** `body_region_read` copies the header once, verifies header invariants, checks 64-bit `offset + aligned_length <= data_capacity`, refuses stale or overwritten `generation - 1` ranges (`offset < write_offset` or `write_offset >= previous_wrap_offset`), refuses ranges past `previous_wrap_offset` (`Wrap_Corruption`), refuses future generations, checks alignment and optional zero-length / serial rules, and copies the payload once into caller memory. A refused read never modifies the destination buffer.

## 6. Evaluation diagrams

### Eager console evaluation (mode `console`)

In mode `console`, every line parses directly (including native `|>` and `_`) into a compact 16-byte SoA AST, compiles to flat 32-bit register bytecode, and runs on the shared VM forcing the root and all `let` bindings from left to right. Effects execute in strict data-flow order.

```
  Console line:  "let x = f(1) in g(2) |> h(x, _)"
         |
         v
  [1] lex_parser.parse_console (16-byte SoA Ast_Node, native |> and _)
         |
         v
  [2] lex_evaluator compiler (32-bit register bytecode + sorted Record_Shapes)
         |
         v
  [3] lex_evaluator VM (Mode = .Console, flat arena-backed frames, O(1) TCO)
         |-- force binding x  ---> calls host f(1)   [effect 1, memoized in 24B Thunk]
         |-- force Call("h"):
         |     |-- arg 1: Name(x) ---> reads memoized thunk (0 extra calls)
         |     |-- arg 2: Call("g") -> calls host g(2) [effect 2]
         |     `-- call host h(x_val, g_val)           [effect 3]
         v
  [4] Result drawer (console_results) draws typed value or error record
```

### Lazy thunk-graph evaluation and cycle detection (mode `declaration`)

In mode `declaration`, record fields and `let` bindings create unforced thunks. Requesting a field path such as `outputs.tools` forces only the nodes on that dependency path. Every thunk transitions through three explicit states: `Unforced -> Computing -> Forced`.

```
  Declaration file (.lex) + read-only bundle
         |
         v
  [1] lex_parser.parse_declaration (caller-owned node pool)
         |
         v
      lexicon {
        inputs  = { ... },          <-- Thunk #1: Unforced (never evaluated!)
        outputs = {
          image = slow_build(...),  <-- Thunk #2: Unforced (never evaluated!)
          tools = recipe(odin, {    <-- Thunk #3: Requested path "outputs.tools"
            src = here(),           <-- Thunk #4: Forced (computes tree hash)
          }),
        },
      }
         |
         v
  [2] Force path "outputs.tools" (Mode = .Declaration)
         |
         |-- Effect check at every Call:
         |     if command.has_effect -> STOP (Effect_Refused, 0 side effects)
         |
         |-- Bounds check at every force:
         |     steps > budget       -> STOP (Step_Bound_Reached)
         |     depth > depth_limit  -> STOP (Depth_Bound_Reached)
         |     stack > 512 KiB      -> STOP (Stack_Bound_Reached)
         |
         `-- Thunk state machine (cycle detection):

               [Unforced] ---force()---> [Computing] ---done---> [Forced(value)]
                                              |                        |
                                      re-entered while              re-forced:
                                        Computing!                returns cached
                                              |                   value (0 steps)
                                              v
                                   STOP: Cycle_Detected
                                   (direct, mutual, record-field,
                                    or cross-file import cycle)
         |
         v
  [3] Canonical serializer (modus:contract/declaration_eval)
      sorts record field keys -> writes validated typed buffer or refusal
```

## 7. Errors and how to read them

A failed evaluation stops at the first refusal and returns one typed record with its source place (line and column from 1, byte offset from 0). In the console, the first line starts with `error: ` and gives the reason in plain words; an export or root refusal follows with the seven integers of its error record (`docs/MODULE_CONTRACT.md`, "8. Errors that diagnose").

### Reading a refusal

```
error: Rectangle has no field widht; its fields are x, y, width, height
```

1. **Where:** line and column (or command and argument number) locate the exact token or expression that failed.
2. **What:** the refusal names the kind mismatch, missing field, invalid member, or bound reached.
3. **What is valid:** when a closed set applies (record fields, enum members, record outputs), the error lists the valid names.

### Refusal kinds, examples, and fixes

| Refusal kind | Concrete example | What failed | How to fix |
|---|---|---|---|
| `Parse_Error` (`Text_Without_End_Quote`, `Unexpected`, `Hash_Not_Valid`, `Word_As_Name`, `If_Then_Missing`, `Let_In_Missing`) | `let with = 1 in with` or `blake3:ABCD` | Invalid syntax, reserved word used as a name, or malformed 64-hex lowercase BLAKE3 hash | Rename bindings away from reserved words; write `blake3:` with exactly 64 lowercase hex digits; close all quotes, braces, and branches |
| `Effect_Refused` | `plans.apply("evening", p)` or `lexicons.install("db_browser")` inside `lexicon.lex` | A command with an effect ran in mode `declaration` | Move the effect command to the console; keep `.lex` declarations pure values |
| `Cycle_Detected` (`Cycle`) | `let a = b, b = a in a` or `a.lex` imports `b.lex` imports `a.lex` | A thunk or imported file forced itself while still computing | Break the circular dependency so each binding or import forms a directed acyclic graph |
| `Step_Bound_Reached` (`Budget_Exceeded`) | `let f = (n) => f(n + 1) in f(0)` | Evaluation exceeded `EVALUATION_BUDGET_STEPS` (33 554 432 steps; charged across VM ops, thunk forces, bulk ops, `=`, and canonical serialization) | Add a base case with `if ... then ... else ...` so recursion terminates |
| `Depth_Bound_Reached` (`Depth_Exceeded`) | 5000 nested non-tail calls or >64 nested `merge_deep` layers | Arena-backed VM frame depth exceeded `EVALUATION_DEPTH_LIMIT` (4096) or `MERGE_DEEP_DEPTH_LIMIT` (64) | Convert recursion to tail calls (O(1) stack) or flatten nested merges |
| `Assertion_Failed` | `assert(port > 0, "port must be positive", port)` | `assert` condition evaluated to `false` | Fix the value that violated the assertion; the refusal detail holds the message |
| `Unknown_Name` / `Unknown_Command` | `unknwon_var`, `foo(1)`, or `catalog`, `follow(...)`, `keys` in a declaration | Identifier is not bound, or names a machine-local table removed from declarations | Bind or connect the module (`m = load("...")`, `s = isolate("...")`, `connect("...")`), fix the spelling, or declare inputs explicitly with `github(...)`, `git(...)`, `archive(...)`, or `declaration(...)` |
| `Field_Unknown` / `Literal_Field_Unknown` | `{ widht = 3 }` or `r.missing` | Record does not declare that field | Check the listed field names in the error sentence |
| `Literal_Field_Missing` | `area({ x = 0, y = 0, width = 3 })` | Required record field omitted; fields have no implicit zero default | Supply every field of the record, or modify an existing record with `r with { width = 3 }` |
| `Literal_No_Type` / `Member_No_Type` | `{ a = 1 }` or `.french` alone on a console line | Untyped literal or enum member has no typed receiver | Pass it to a typed parameter or compose it with `record with { ... }` |
| `Member_Unknown` | `settings.set(font = .comic)` | Member name is not in the parameter's enum | Choose one of the enum members listed in the error |
| `Argument_Unknown` / `Argument_Twice` / `Argument_Missing` | `grow(r, r, by = 2)` | Named argument unknown, passed both positionally and by name, or missing | Match parameter names from the hint line; place named arguments last |
| `Type_Error` (`Operator_Kinds`, `With_Kinds`, `Condition_Not_Boolean`, `Not_A_Function`, `Not_A_List`, `Value_At_Border`, `Unit_Mismatch`, `Parameter_Kind`, `Index_Out_Of_Bounds`, `Duplicate_Field`, `Field_Name_Invalid`, `Empty_Separator`) | `if 1 then 2 else 3`, `64 MiB + 1`, or `split("a", "")` | Wrong value kind, incompatible or non-exact unit, out-of-bounds index, duplicate dynamic key, or empty separator | Match operand kinds, compatible exact units, valid bounds, and non-empty separators |
| `No_Matching_Arm` | `match 5 { 1 => 10, 2 => 20 }` | No arm pattern and guard of `match` matched the scrutinee | Add a matching arm or a trailing wildcard arm `_ => ...` |
| `Division_By_Zero` / `Overflow` | `10 / 0` or `9223372036854775807 + 1` | Zero divisor or signed 64-bit arithmetic overflow | Guard divisors with `if d = 0` and keep arithmetic within signed 64-bit bounds |
| `Import_Path_Refused` / `Import_Not_Found` | `import("../other.lex")` or `import("missing.lex")` | Path escapes tree, lacks `.lex` suffix, or is absent from the input bundle | Use a relative path inside the tree ending in `.lex` and include it in the lexicon tree |
| `Pool_Exhausted` (`Calls_Full`, `Lists_Full`, `With_Pairs_Full`, `Imports_Full`) | Too many calls, list items, `with` pairs, or imported files in one evaluation | Fixed zero-allocation workspace pool filled | Reduce collection size or split the declaration |
| `Recipe_Refused` | `recipe(module(blake3:...), { source = blake3:... })` | The arguments of a recipe do not convert to the record of the service `recipes`; the detail gives the words of the refusal | Give each input as `here()` or `module(...)` at the first level of the arguments, and `source_date` as an integer of 0 or more |
| `Tree_Absent` | `modus.catalog` with a pin of `modus` whose tree the tree source does not hold | The evaluation reached a tree that its tree source does not hold; the detail is its hash, the place the input | Give the tree to the tree source, or fetch it and evaluate again |
| `Archive_Absent` | A root archive input names a missing tree | The detail names the input whose pin matched the declaration | Use `recipes.build_lexicon` with the declared origin in the plan |
| `Git_Absent` | A root Git branch or tag input names a missing tree | The detail names the input whose address and reference matched its pin | Use `recipes.build_lexicon` with the declared origin in the plan |
| `Input_Not_Pinned` | `inputs = { gt = github("o/gt", branch = "main") }` with no pin of `gt` | An input source has no pin in `pins.lex` | Run `lexicons.update`, or `modustool pins update` on the host |
| `Pin_Not_Declared` | a pin `old` in `pins.lex` and no input `old` | A pin names no input of its lexicon | Remove the pin with `lexicons.update` |
| `Input_Name_Reserved` | `inputs = { here = … }` | An input has the name of a name of the evaluation, or `inputs` | Give the input another name |
| `Output_Name_Reserved` | `outputs = { source = here() }` | An output is named `inputs`, `source` or `outputs`, which a reference reads apart from its outputs | Give the output another name; `x.source` gives the tree |
| `Outputs_Read` | `gt.outputs.window` | The value of a lexicon is its outputs | Read `gt.window` |
| `Input_Override_Not_Reference` | `lexicon { inputs = { ... }, outputs = { ... } } with { inputs.modus = ... }` | An input override applies to a declaration reference, not a lexicon record made in the same evaluation | Override inputs on a declaration reference from `declaration(...)` or a pinned input |
| `Unserializable_Value` | Declaration evaluating to a bare `Function` | Requested output cannot cross the canonical declaration border | Select a concrete field (integer, boolean, text, hash, list, record, plan, or lexicon) |

## 8. Frequent tasks reference

| Task | Lex expression |
|---|---|
| List running processes and filter by name | `processes() \|> where(name = "server")` |
| Select columns and sort a table | `processes() \|> where(threads > 1) \|> columns(name, slot, resident) \|> sort("resident")` |
| Read typed log facts | `log.records(0) \|> facts(log_reader.Fact_Probe) \|> where(probe_number = 7)` |
| Pass piped value into a non-first argument | `compile(src, t) \|> bytes(t, 0, _) \|> assemble(f)` |
| Update one field of a record | `r with { width = 10 }` |
| Bind local values and define a helper function | `let double = (x) => x * 2 in map([1, 2, 3], double)` |
| Filter and transform a list | `[1, 2, 3, 4] \|> filter((x) => x > 2) \|> map((x) => x * 10)` |
| Change one setting with a named enum argument | `settings.set(keyboard_layout = .french)` |
| Watch live errors from a record output | `server.requests \|> where(status >= 500)` |
| Capture the first N matching stream records as a table | `server.requests \|> where(status = 404) \|> first(5)` |
| Start a server with audited log and wired input | `start("server", audit("server") + wire(shop.orders, server.orders))` |
| Keep filtered server errors in collector | `start("server", keep(server.requests \|> where(status >= 500)))` |
| Merge two record outputs into one wiring list | `merge(alpha.requests, beta.requests)` |
| Verify the hash chain of collector act records or an audit space | `collector.verify_chain()`, `collector.space_verify(space)` |
| Inspect a plan difference without applying (after `connect("plans")`) | `plans.difference(rows)` |
| Apply a plan after trusted-display approval | `plans.apply("evening", plan { locks = { settings = { appearance = .dark } } })` |
| Roll back to the previous or numbered applied plan | `plans.rollback()`, `plans.rollback(4)` |
| Freeze a store tree into `recipes` and get its `here()` hash | `recipes.ingest_tree("hello")` |
| Build a lexicon store's default output with optional verification | `recipes.build_lexicon("db_browser")`, `recipes.build_lexicon("db_browser", "verify")` |
| Inspect realisation provenance of a recipe hash | `recipes.provenance("<recipe_hash>")` |
| Deliver a built or cached module into `module_files` | `recipes.deliver_module("<output_hash>", "module", "db_browser")` |
| Install a lexicon module into `module_files` in one step | `lexicons.install("db_browser")`, `lexicons.install("db_browser", "verify")` |
| Create a lexicon, compile a C file in it, and run its `main` export | `lexicons.new("hello")`, `build("hello", "hello.c")`, `run("hello")` |
| List pins of a loaded lexicon (after `connect("lexicons")`) | `lexicons.pins("hello")` |
| Find the outputs of a loaded lexicon by subject and keyword | `lexicons.search("hello", "graphics bitmap")` |
| Start a boot-image module or installed disk process | `start("notes")`, `start("db_browser", "<hash>")`, `start("db_browser")` |
| Show all commands or help on one name | `help()`, `help("start")`, `help("let")` |
| Leave an active child lexicon console | `exit()` |

## 9. Formatting, linting and evaluation (`modustool lex`)

`modustool` includes a canonical formatter and a static linter backed by the freestanding `lex:lex_tools` package (`src/md/features/lex_tools.md`), and an evaluation through the one evaluator (`src/md/features/lex_json_projection.md`).

```
nix develop -c modustool lex fmt lexicon.lex pins.lex
nix develop -c modustool lex fmt --check lexicon.lex
nix develop -c modustool lex lint lexicon.lex
nix develop -c modustool lex eval pins.lex --json | jq .
```

- **`modustool lex fmt [--check] <file>...`:** Formats each `.lex` file in place with 2-space indentation, canonical spacing around operators and delimiters, preserved record field order, preserved comments and string literals (including escapes and `${...}` interpolations), and one trailing newline. Formatting is strictly idempotent (`format(format(x)) == format(x)`). With `--check`, the command modifies no file and exits with status 1 if any file differs from its canonical form.
- **`modustool lex lint <file>...`:** Checks each file without evaluating effects and prints `path:line:column: severity: kind: message` diagnostics, exiting with status 1 when any diagnostic is found. Checked conditions:
  - **Errors:** malformed tokens (unterminated strings, unrecognized bytes, malformed `blake3:...` hashes), parse errors, duplicate record fields, and empty or non-callable `|>` targets.
  - **Warnings:** empty or comment-only files, unused `let` bindings, shadowed `let` bindings, redundant parentheses (`((expr))` or single-atom `(atom)`), empty records (`{}`), and empty lists (`[]`).
- **`modustool lex eval <file> [<field path>] [--json]`:** Evaluates the file in mode `declaration` with the evaluator of modus, forces each field, or the field path alone, and prints the value on one line: in Lex notation, or, with `--json`, as its JSON projection. `import("path.lex")` reads a file of the folder of the file, and an input reads the `pins.lex` beside it. The tree source is the tree of the files that git tracks in the repository: `here()` is the tree of the folder of the file in it, and `declaration(blake3:...)` or an input that names another tree stops with `Tree_Absent`. `catalog` has no value in a declaration. The command prints the refusal of the evaluator, with its place, and exits with status 1. The JSON projection:
  - A record is an object with its fields in the byte order of their names, a list an array, a text a string, a boolean `true` or `false`.
  - An integer within ±9007199254740991 (2^53 − 1, the largest integer that every JSON reader keeps exactly) is a number; past it, `{"$integer": "<decimal>"}`. An integer with a unit is always `{"$integer": "64", "$unit": "MiB"}`.
  - Each other kind is an object with one `$` key, which no field name of Lex can be: `{"$member": "Read"}`, `{"$hash": "blake3:..."}`, `{"$module": "blake3:..."}`, `{"$tree": "blake3:..."}`, `{"$store": {"name": ..., "rights": [...]}}`, `{"$recipe": {"arguments": ..., "builder": ..., "recipe": ...}}`, `{"$plan": {...}}`, `{"$lexicon": {...}}`, `{"$declaration": "blake3:..."}` for an input value, `{"$declaration": {"overrides": [{"path": ..., "value": ...}], "tree": ...}}` for one with overrides, and `{"$entry": {"name": ..., "recipe": ...}}` for an output entry, also as the `builder` of a `$recipe`.
  - A value that holds a function has no form: the command refuses it.
  - The JSON is computed when a program asks. No JSON file stands beside a `.lex` file.

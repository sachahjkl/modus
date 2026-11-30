# The JSON projection of a Lex value

`modustool lex eval <file> [--json]` evaluates a Lex declaration file on the host with the one evaluator, and prints its value. With `--json`, it prints the JSON projection of the value. The terms JSON projection and Canonical output are in [`docs/glossary/code.md`](../../../docs/glossary/code.md).

## Purpose

A program of the host that reads a declaration (jq, a script of a workflow, an editor, a bot that proposes the update of a pin) must not carry a Lex parser. It asks the tool for the value, in JSON, at the moment that it reads it. Lex stays the one source of the value: the JSON is computed on demand, and never stored.

## Constraints

- [declarations.md](declarations.md): one parser, one evaluator; a lock in a second format is refused. The projection reads the canonical output of the evaluator (`modus:contract/declaration_eval`), never the text of the file.
- The projection is total over the canonical output and loses nothing: each value has one JSON form, and two different values never have the same form. A value that has no form is refused with a sentence; nothing is dropped in silence.
- The evaluation on the host is the evaluation of modus: no effect, no network, no file past the `import` of a `.lex` file in the folder of the file.
- RFC 8259, section 6: a reader keeps an integer exactly only within ±(2^53 − 1). Many readers (JavaScript, jq) read every number as a double.

## The chosen form

### What the command evaluates

The tool reads the file, evaluates it in mode `declaration` with `lex_evaluator.declaration_evaluate_to_buffer`, and checks the canonical output with `declaration_eval.output_validate` before it reads it. The canonical writer forces every thunk, so the projection never meets a thunk. A field whose evaluation fails stops the whole command with the refusal of the evaluator.

- `import("path.lex")` reads `path.lex` in the folder of the file, after `declaration_eval.declaration_path_valid`. No other file is read.
- `here()`, `declaration(blake3:...)` and the binding `catalog` have no value on the host: the evaluator refuses them, and the command prints that refusal. modus evaluates a declaration that needs them.
- The pools of the evaluator grow by scale, as in the evaluation process, up to the largest scale. The output buffer doubles until the value fits, up to `LEX_EVAL_OUTPUT_BYTES_MOST`.

### The forms

A JSON string, number, boolean, array, and object with Lex field names are the Lex text, integer, boolean, list and record. Each other kind is an object with one key that starts with `$`. A Lex field name starts with a letter or `_` (docs/LEX.md, "Names, reserved words, and comments"), so a `$` key never meets a field of a record, and a reader tells the two apart by the first byte of the key. The writer refuses a field name that is not a Lex name, so that this stays true.

| Lex value | JSON |
|---|---|
| Record | An object. The fields come in the canonical order: the byte order of their names, as the evaluator writes them. |
| List | An array, in the order of the list. |
| Text | A string, written by `foundation.json_string_write`, the one JSON string writer of the tool: `"` and `\` are escaped; a line end is `\n`, each other control byte and DEL is `\u00XX`; `<`, `>` and `&` are `\u003c`, `\u003e` and `\u0026`, so that a page can hold the JSON; U+2028 and U+2029 are `\u2028` and `\u2029`. Every other character stays as its UTF-8 bytes. |
| Boolean | `true` or `false`. |
| Integer within ±(2^53 − 1) | A number. |
| Integer past ±(2^53 − 1) | `{"$integer": "<decimal>"}`. |
| Integer with a unit | `{"$integer": "<decimal>", "$unit": "<unit>"}`: the unit as Lex writes it (`bytes`, `KiB`, `MiB`, `pages`, `blocks`, `ns`, `us`, `ms`, `s`). The name of a unit is unique over the two families, so it gives the kind too. |
| Member | `{"$member": "<name>"}`. |
| Hash | `{"$hash": "blake3:<64 hexadecimal digits>"}`. |
| Module reference | `{"$module": "blake3:<hex>"}`. |
| Tree reference | `{"$tree": "blake3:<hex>"}`. |
| Release pointer input | `{"$follow": {"name": "<text>", "publisher": "blake3:<hex>"}}`. |
| Store grant | `{"$store": {"name": "<text>", "rights": ["<member>", ...]}}`. |
| Recipe | `{"$recipe": {"arguments": <value>, "builder": "blake3:<hex>", "recipe": "blake3:<hex>"}}`. |
| Plan, project | `{"$plan": <record>}`, `{"$project": <record>}`. |
| Function, table, handle, bytes, stream | No form. The evaluator refuses the value (`Unserializable_Value`), and the command prints its sentence. |

- **The bound of a number** is a format property of JSON readers: 2^53 − 1 = 9007199254740991. The integer 9007199254740991 is a number; 9007199254740992 is `{"$integer": "9007199254740992"}`. The tagged form is always a string of digits, so that a reader of the tagged form has one type to read.
- **A unit integer is always tagged**, even when it is small: a bare number would lose its unit.
- **The depth** of the JSON is the depth of the canonical output, which `declaration_eval.OUTPUT_DEPTH_LIMIT` bounds (64). The writer recurses with the same bound.
- **The output** is one line of JSON with no space, then a newline: the same value gives the same bytes.

### Without `--json`

The command prints the value in Lex notation, on one line: the literal of each kind that has one (`{ a = 1 }`, `[1, 2]`, `"text"`, `.member`, `blake3:...`, `64 MiB`, `module(blake3:...)`, `store("kernel", .Read)`, `follow(publisher = blake3:..., name = "...")`, `plan { ... }`, `project { ... }`). A tree reference and a recipe have no literal in Lex: they print as `tree(blake3:...)` and `recipe(blake3:<recipe>, builder = blake3:..., arguments = ...)`. A person reads that form; Lex does not parse it.

## Refused forms

- **A JSON lock stored beside the Lex one** (`pins.json`, `project.json`). Two files for one fact, with a check that they agree, and a reader that trusts the one that is late. The projection is computed when a program asks.
- **A JSON reader in modus.** modus reads its declarations in Lex only. JSON is for the programs of the host; the projection is a writer in the tool.
- **A hash, a member or a reference as a bare string** (`"blake3:..."`, `".Read"`). A Lex text can hold the same bytes, and the projection would then give two values one form. The `$` key costs one step of a path in jq (`.tree."$hash"`) and keeps every value apart.
- **Every integer as a string, or every integer tagged.** The common integer (a count, a port, a date) would cost a conversion in each reader, for a case that most declarations never reach.
- **An integer past the bound as a number.** A reader that reads a double changes its last digits with no error.
- **The order of the source for the fields.** The canonical output has no order of the source: it sorts the fields by name, so the same value from two texts gives the same JSON.
- **A projection written by the evaluator package.** The evaluator writes the canonical output, which modus checks and hashes; a second writer there would be a second contract of the system. The projection reads that output, in the tool.

## Subtle points

- `{"$integer": "5"}` alone never appears: an integer of 5 with no unit is the number `5`. A tagged integer with no `$unit` appears only past the bound.
- A record field named `integer` is the JSON key `"integer"`: the `$` keeps it apart from the tag.
- The command reads only the file and its imports: the value of a file with no import depends on its bytes alone.

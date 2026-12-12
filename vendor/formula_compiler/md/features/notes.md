# Typed compile-time notes (`@(...)`)

## Purpose

Programs need structured metadata on declarations, struct fields, enum members, and parameters to drive JSON codecs, CLI parsers, preference screens, inspector overlays, node-graph catalogs, IPC marshaling, and live visual editors (`gui_designer`). Go and Odin use raw strings (`json:"name,omitempty"`), which skip type checking and force every library to invent an ad-hoc string parser. Formula instead attaches typed compile-time constant values through the existing `@(...)` syntax.

## Design

### Unified `@(...)` syntax

Any compile-time constant Formula value — typically a struct literal or a zero-sized marker type — can be attached via `@(...)` to:

- Top-level declarations (`struct`, `enum`, `union`, `proc`, `const`, `var`)
- Struct fields
- Enum variants
- Procedure parameters

For zero-sized marker structs (`Skip :: struct {}`), `@(json.Skip)` is accepted as shorthand for `@(json.Skip{})`.

```formula
Editor_Prefs :: struct {
	@(ui.Section{"Typography"})
	@(json.Field{name = "font_size"})
	@(ui.Slider{label = "Font size", min = 10.0, max = 32.0, step = 1.0, unit = "pt"})
	font_size: f32,

	@(json.Skip)
	@(ui.Hidden)
	dirty_generation: u64,
}
```

### Namespacing, storage, and zero runtime cost

- **The note's `typeid` is its namespace**: one field can carry `@(json.Field{...})`, `@(ui.Slider{...})`, and `@(cli.Flag{...})` together with zero key collisions and no central registry.
- **Type-checked at compile time**: field names, types, and enum values inside `@(...)` are checked by the normal typechecker.
- **Zero binary overhead by default**: notes exist in compile-time metadata (`#run`, `#insert`, and build programs via `base:compiler`). Only code that explicitly asks for runtime reflection emits note data into `.rodata`.
- **Source spans for tooling**: `base:compiler` exposes `(file, byte_start, byte_end)` for annotated declarations so tools such as a live `gui_designer` can cleanly rewrite `@(design.Preset)` constant struct literals back into `.fm` source files without fragile regex editing.

### Deterministic evaluation

Every note expression is a pure compile-time constant evaluated during typecheck, before `#run` or build-program waves read it. Parallel compilation waves therefore observe identical note values under every thread count and schedule.

## Refused forms

- **Go/Odin string tags (`field: int "json:foo,omitempty"`)**: untyped, unverified at compile time, and forces every consumer to build a micro-parser.
- **Compiler-hardcoded serialization or UI attributes**: note structs live in normal Formula modules (`std:encoding/json`, `std:command_line`, `gt:ui`, user packages), not inside the compiler.

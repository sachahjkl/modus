# Data-oriented language constructs

## Purpose

Formula targets high-throughput systems code (`src/`, Modus, Trame, `designer`, and native desktop tools). Everyday data-oriented code still suffers from three recurring sources of friction: manual bit-masking and layout boilerplate, conservative optimizer assumptions across slices and dispatch loops, and repetitive per-field reflection/serialization/UI code.

This file records the intent of the next four waves of language constructs in the Jai lineage, ordered by dependency and impact. Every construct must have zero runtime overhead when unused, preserve byte-for-byte build determinism across thread counts, and keep `bootstrap/seed` bootstrapping `src/` cleanly.

## Wave A: Layout and scope ergonomics (implemented)

### 1. Typed `bit_field` backing integers

```formula
Node_Sym :: bit_field u32 {
	index: u32          | 28,
	tag:   Node_Sym_Tag | 4,
}
```

- **Semantics:** Backed by a single integer type (`u8`, `u16`, `u32`, `u64`, `u128`, or explicit-endian `u16le`..`u64be`). Fields pack LSB-first in declaration order; total width must not exceed the backing integer's bit width.
- **Lowering:** Field reads and writes lower directly to shifts and masks in SSA IR, with zero runtime overhead and full SROA support.
- **Why:** Replaces raw bit-mask magic constants in `src/checker/` (`node_symbols`), `src/ir/` (`Ir_Function.flags`), `src/codegen/encoder.fm` (ModR/M, REX, VEX), binary format headers (`pe.fm`, `elf_obj.fm`, `modus.fm`), and Modus hardware registers.

### 2. `#place` overlaid struct views

```formula
Vector4 :: struct {
	x, y, z, w: f32,
	#place x; xy:  Vector2,
	#place x; xyz: Vector3,
	#place x; r, g, b, a: f32,
	#place x; e: [4]f32,
}
```

- **Semantics:** Places the following field declaration(s) at the byte offset of the named sibling field. The struct's total size and alignment are the maximum across all primary and placed fields.
- **Why:** Eliminates nested anonymous `#raw_union` boilerplate in math types, binary headers, and hardware descriptors while preserving flat field access (`v.xy`, `v.rgb`, `v.e[i]`).

### 3. Caller-scoped `defer` inside `#expand`

- **Semantics:** Inside an `#expand` macro body, `defer` statements execute when the *caller's* enclosing lexical block exits (in standard LIFO order alongside the caller's own defers).
- **Why:** Turns repetitive guard pairs (`mark := memory.arena_mark(s); defer memory.arena_reset(s, mark)`, mutex scopes, profiler zones, `push_context` helpers) into one-line library calls with zero new keywords.

## Wave B: Data-oriented runtime performance (implemented)

### 4. `#no_alias` on slice and pointer parameters

```formula
axpy :: proc(dst: #no_alias []f64, src: #no_alias []f64, s: f64)
```

- **Semantics:** Promises that memory accessed through a `#no_alias` parameter does not overlap memory accessed through any other pointer or slice parameter for the duration of the call.
- **Debug verification:** In non-release builds, the compiler emits slice-range overlap checks at procedure entry for pairs of `#no_alias` slices so aliasing bugs fail immediately instead of silently miscompiling.
- **Release codegen:** Feeds directly into `opt_alias_analyze` (`src/ir/opt_alias_loads.fm`) and `loops_vectorize` (`src/ir/vectorize.fm`), unlocking LICM, load forwarding, FMA accumulation, and overlap-check-free SSE2/AVX2 vector loops.

### 5. Multi-slice zip loops

```formula
for &dst, a, b in out, xs, ys {
	dst = a * s + b
}
```

- **Semantics:** Iterates multiple slices (or fixed arrays) in lockstep over `0 ..< min(len(s0), len(s1), ...)`, optionally with `&` for mutable element references and a trailing index variable.
- **Lowering:** Computes the shared trip count once before the loop, proving every element access in bounds without `#no_bounds_check` and exposing a single canonical induction variable to `vectorize.fm`.

### 6. `@(cold)` procedures and `#unlikely` / `#likely` branch hints

- **Semantics:** `@(cold)` marks error handlers, panic helpers, and slow growth paths (`program_error`, `arena_grow`); `#unlikely(cond)` and `#likely(cond)` annotate branch conditions.
- **Lowering:** Propagates block-temperature weights into `x64_ra.fm` and `ssa_emit.fm` so cold blocks sink after the procedure epilogue and hot-path registers do not spill to satisfy cold-only calls.

### 7. `#threaded switch` and `continue switch(next_expr)`

```formula
#threaded switch op {
case .Add:
	// ...
	continue switch(code[pc])
case .Halt:
	return acc
}
```

- **Semantics:** Structured threaded dispatch over dense integer or enum values. Each `continue switch(expr)` emits a direct indirect jump through the jump table at the end of its case arm rather than branching back to one shared loop header.
- **Why:** Matches C's GNU computed-goto performance on bytecode VMs (`benchmarks/interp`, `benchmarks/expr_vm`, `src/checker/comptime.fm`) and DFA lexers without unsafe label pointers.

## Wave C: Compile-time power and zero-copy data (implemented)

### 8. Compile-time `#for` over `type_info(T).fields` and `type_info(E).variants` with `@(...)` note queries

Builds directly on typed compile-time notes ([notes.md](notes.md)).

```formula
inspect_struct :: proc(ctx: ^ui.Context, v: ^$T) -> (changed: bool) {
	#for f in type_info(T).fields {
		#if !f.has_note(ui.Hidden) {
			#if f.type == f32 && f.has_note(ui.Slider) {
				s :: f.note(ui.Slider)
				changed |= ui.slider_f32(ctx, s.label, &v.(f), s.min, s.max)
			} else #if f.type == bool {
				changed |= ui.checkbox(ctx, f.name, &v.(f))
			}
		}
	}
	return changed
}
```

- **Compile-time field descriptors (`type_info(T).fields`):** Each iteration binds a compile-time field descriptor `f` with `f.name` (`string`), `f.type` (`typeid`), `f.offset` (`int`), `f.has_note(Note_Type)` (`bool`), and `f.note(Note_Type)` (`Note_Type`), plus typed lvalue access `v.(f)` (and `&v.(f)`).
- **Compile-time variant descriptors (`type_info(E).variants`):** Analogous compile-time unrolling over enum members (`v.name`, `v.value`, `v.has_note`, `v.note`) and tagged-union variants.
- **Lowering:** Unrolls completely during Pass 4 / monomorphization before IR lowering. Dead `#if` branches are discarded; the backend emits straight-line direct field accesses with zero RTTI tables, zero `any` boxing, and zero runtime loops.
- **Primary consumers:**
  - **Trame `designer` & `gui_toolkit`:** One generic inspector panel, preset serializer, and undo-diff engine driven by `@(ui.Slider{...})`, `@(ui.Color_Picker)`, `@(ui.Section{...})`, and `@(ui.Hidden)` notes on widget and document structs.
  - **`tools/` (`formulatool`, CLI parsers, binary/JSON codecs):** Declarative flag structs (`@(cli.Flag{...})`), zero-overhead JSON/binary codecs, and SoA table compaction helpers.

### 9. `#bake_arguments` (partial specialization)

- **Semantics:** `specialized :: #bake_arguments(generic_proc, flag = true, cmp = less_u64)` produces a specialized procedure with selected constant or procedure parameters folded into the body.
- **Why:** Eliminates inner-loop mode branches and indirect callback calls in sorting, rendering, hashing, and codegen emitters without copy-pasting specialized functions.

### 10. `#modify` clauses on polymorphic procedures

- **Semantics:** Runs a compile-time block at polymorphic instantiation time that inspects or rewrites bound `$T` parameters before typechecking the body (for example, collapsing same-sized integer types or normalizing `[N]T` to `[]T`).
- **Why:** Reduces monomorphization bloat and compile time while keeping call sites concise.
- **A call of the procedure in its own block is a cycle**: the block runs before the instance exists, so the call needs the block again before it ends. It is an error at the call, `` the `#modify` block of `only_ints` calls `only_ints`, whose block is not done `` (`SYMBOL_MARK_MODIFY_RUNNING`), as a `#run` that calls the procedure of its body is. Until 2026-12-11 the check ran the block again until the stack of the compiler ended (`formulatool fuzz`, seed 480001533; `tests/error_modify_cycle.fm`).

### 11. Relative pointers and relative slices (`#rel(i32) ^T`, `#rel(i32) []T`)

- **Semantics:** Stores a signed `i16` or `i32` byte offset relative to the pointer's own storage address (`0` denotes `nil`). Dereferencing computes `rawptr(uintptr(&p) + uintptr(isize(p.offset)))`. Relative slices pair a relative base offset with a `u32`/`u16` length.
- **Why:** Cuts pointer memory footprint in half for ASTs, BVHs, and UI trees, and enables zero-copy `mmap` loading of assets, caches, and Modus IPC buffers with zero pointer relocation.

## Wave D: Next-generation layout and structured parallelism (implemented)

### 12. Typed-index slices (`[Distinct_Id][]T`)

- **Semantics:** Extends `[Enum]T` key enforcement to dynamic slices keyed by a `distinct` integer handle (`types: [Type_Id][]Type_Info`). Indexing requires the exact key type; `for id, &elem in table` binds `id` with the key type. Representation stays identical to `[]T`.

### 13. Target-width `#simd[auto]T` and `#soa` vector loops

- **Semantics:** Selects the active `--cpu` register width (128-bit SSE2 on `baseline`, 256-bit AVX2 on `x86-64-v3`, 512-bit when AVX-512 lands) and lowers `for #simd` over slices and `#soa` tables with an automatic scalar tail.

### 14. `#aosoa[N]T` and `@(hot)` / `@(cold)` field groups

- **Semantics:** Packs hot fields into `N`-lane cache-line-aligned AoSoA tiles while routing `@(cold)` fields (`name`, `doc`, `debug_loc`) into a separate cold slab, preserving a single logical struct definition.

### 15. Statically verified `#pure` and `for #parallel`

- **Semantics:** Extends `"contextless"` call-graph verification to `#pure` (no global writes; mutations restricted to explicit parameters). Enables compiler-checked data-race-free `for #parallel` over `#no_alias` slices and stronger LICM/CSE/constant-folding in `src/ir/`.

## Refused forms

- **Text-macro or preprocessor metaprogramming:** `#for type_info(T).fields` and `#bake_arguments` operate on typed AST/type tables, never unparsed token streams.
- **Mandatory runtime RTTI for generic inspection:** `#for type_info(T).fields` generates static monomorphized code with zero `.rodata` reflection tables unless a runtime `type_info` lookup is reachable.
- **Borrow-checker lifetime annotations:** Data-race freedom for `for #parallel` relies on `#pure` + `#no_alias` disjoint slices, not viral lifetime parameters.

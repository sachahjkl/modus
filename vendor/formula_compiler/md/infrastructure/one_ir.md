# One IR: one lowering, every consumer reads the IR

Status: **Decided by the owner on 2026-12-09. Steps 1 to 4 are implemented: each procedure goes through the IR in debug and release, and the AST backend of x86-64 is gone. All 6 steps are implemented: debug, release, `#run`, `#modify`, and WASM all read the same SSA IR. The AST x64 backend, the ~9,200-line AST `#run` interpreter, and the ~8,435-line AST WASM backend (`src/codegen/wasm_*.fm`) are all deleted.** This file gives the target architecture of the self-hosted compiler (`src/`), the gap with the code of today, and the plan that closes the gap. [compiler_architecture.md](compiler_architecture.md) states the rule ("One pipeline and one IR", and "A second backend for debug" in "Refused forms"). The x86-64 code generator follows it since step 4; `#run` and WASM still read the AST.

## Purpose

- **One place gives the semantics of the language**: the lowering from the typed AST to the SSA IR. Each construct of the language (`switch` with patterns, the ternary, `defer`, `using`, `or_return`, closures) is written once, there.
- **Debug, release, `#run` and each target read the same IR.** A difference between two of them comes from a pass or from an instruction selector, never from a second reading of the source.
- **A new construct costs one change**, in the lowering. Before step 4 the ternary `Expr_Ternary` appeared at 35 places in 17 files; after it, at 21 places in 13 files, the checker, the lowering, reachability and WASM among them.

## The gap today

| Path | Implementation today | Size (lines) |
|---|---|---|
| Debug and release x64 | The IR (`ir/lower*.fm`, the passes, `ir/x64_ra.fm`, `codegen/ssa_emit.fm`) | ~26,600 |
| `#run` | A tree-walking interpreter of the AST (`checker/comptime.fm`) | ~8,200 |
| WASM | A second AST backend (`codegen/wasm_call.fm`, `wasm_emit.fm`, `wasm_expr.fm`, `wasm_stmt.fm`) | ~8,400 |

Until step 4, x64 had a third reading: the AST backend (`codegen/ast_expr.fm`, `ast_stmt.fm`, `ast_call.fm`, `ast_proc.fm`, ~15,200 lines) and its passes on the AST (`codegen/optimize.fm`, `sroa.fm`, `regalloc.fm`, `float_opt.fm`, `simd_opt.fm`, ~8,600 lines). It was the only debug path before step 3, and a **silent fallback for each procedure** in both modes until step 4: a procedure took it when `ir.lower_procedure` or `ir.x64_allocate` refused it, and until the round "Step 2, conventions, the startup and `--no-simd`" when the check of the calling convention or `--no-simd` refused it.

### The measure

Until step 4, `formula --release --no-fallback build` (and `test`) printed one line for each procedure that took the AST backend, then the total, and failed. A line named the procedure, the source line that the lowering refused, and the line of the compiler that refused it:

```
error: procedure `make_temp_bin_path` takes the AST backend at src/driver/build.fm:264:35 `_, _ = strings.builder_write_i64(&b, pid)`, refused at src/ir/lower_expr.fm:2321
error: 387 of 2423 procedures take the AST backend
```

Since step 4 the same line is the internal error of each refusal, with no flag ("Step 4: one code generator").

- **The refusal place comes from `#caller_location`.** `lower_reject`, `lower_fail` and `lower_refuse` (`ir/lower.fm`) and `ssa_refuse` (`codegen/ssa_emit.fm`) take it as a default parameter, so each of the refusal points names itself with no table of causes to keep. The place is for the report only: each refusal sets `Lower_Failure.refused`, and the report reads that flag. A compiler that gives no place to `#caller_location` (the seed before its fix) then gives a poorer report, never an empty procedure taken for a success.
- **The source line comes from `Lowerer.current_node`**, which `lower_stmt`, `lower_expr_scalar`, `lower_expr_into` and `lower_address` set at entry. Most refusals are in a catch-all `case:`, so the line of the compiler alone does not name the construct.
- **The first refusal wins.** A later one is a consequence of it.
- **The report runs on the main thread, in ascending symbol order**, so it is the same for each thread count.
- **`formula ir <file> [proc]` prints the IR** as lowered, and with `--release` after each phase of `optimize_release` and with the register or frame slot of each value (`src/ir/print.fm`). `optimize_trace_builder` carries the trace; only that command sets it.

The counts at c213697 (2026-12-09), release mode:

| Input | Procedures on the AST backend |
|---|---|
| `src/driver` (the compiler) | 387 of 2,423 (16%) |
| `tests/*.fm` and `tests/language/*.fm` (279 files, a procedure counted in each file that uses it) | 4,170 of 13,603 (31%) |

After the first round of step 2 (below), the compiler has 165 of 2,430 procedures on the AST backend (7%) and the tests 2,359 of 12,923 (18%). After the second round, 113 of 2,443 (4.6%) and 1,281 of 12,402 (10%).

The largest causes in the tests at c213697, by refusal place:

| Refusals | Place | Construct |
|---|---|---|
| 772 | `lower_expr.fm` `lower_builtin_call`, `case:` | builtins and intrinsics with no IR form: `intrinsics.syscall`, atomic `load` and `store` |
| 743 | `lower_expr.fm` `lower_expr_into`, last line | aggregate expressions with no form "into memory" |
| 586 | `lower_stmt.fm` multi-value `return` | `return f(...)` where `f` returns several values |
| 428 | `lower_expr.fm` `lower_address`, `case:` | address of a ternary, of a call result, `context.<field>` |
| 407 | `lower.fm` `lower_procedure` | a local of a type with no IR form |
| 216 | `lower_expr.fm` `lower_expr_scalar`, call | a call through a procedure value in a local or a parameter |
| 204 | `lower_expr.fm` direct call | argument count differs from the parameter count: default parameters and `#caller_location` |
| 129 | `lower_stmt.fm` `#secure` assignment | `#secure` stores (`std:crypto`) |

Until step 4 the language had four readings of its semantics: AST x64, IR x64, AST interpreter and AST WASM. It has three now: IR x64, the AST interpreter and AST WASM. The differential fuzzer (`debug == release == #run`, [fuzzing.md](fuzzing.md)) finds a divergence after the fact. It does not prevent one.

## The target

```mermaid
flowchart TD
    SRC["Source files .fm<br/><i>[]u8</i>"]

    SRC -->|"[]u8"| LEX["Lexer"]
    LEX -->|"[]Token"| PAR["Parser"]
    PAR -->|"Ast<br/>(syntax nodes, no types)"| CHK["Checker<br/>names, types, polymorphism,<br/>patterns, completeness"]
    CHK -->|"Program<br/>(typed AST + symbol table)"| LOW["Lowering AST → IR<br/>Braun SSA, one pass<br/>★ only place that knows the semantics"]

    CHK -.->|"#run: procedure to evaluate"| LOW
    LOW -->|"Ir_Function<br/>(SSA, typed operations)"| IR[("SSA IR<br/>no switch, pattern,<br/>ternary, defer, using")]

    IR -->|"Ir_Function"| INTERP["IR interpreter<br/>(#run)"]
    INTERP -.->|"Ct_Value<br/>(constants)"| CHK

    IR -->|"Ir_Function"| PASSES["Release passes<br/>inline, SROA, GVN, LICM,<br/>if-conversion, vectorisation"]
    PASSES -->|"optimised Ir_Function"| SEL
    IR -->|"Ir_Function<br/>(debug: no pass)"| SEL

    SEL["x64 selection<br/>+ linear scan<br/>(one allocator in both modes)"]
    SEL -->|"Byte_Buffer<br/>(bytes + relocations)"| OBJ

    IR -->|"Ir_Function"| WASM["WASM selection<br/>(stackifier)"]
    WASM -->|"Byte_Buffer<br/>(bytes + relocations)"| OBJ

    OBJ["Container writers<br/>ELF · PE32+ · COFF · Modus · EFI · .wasm"]
    OBJ -->|"[]u8"| OUT["Executable / object"]
```

### The contracts between the stages

| Stage | Input | Output | It does not know |
|---|---|---|---|
| Lexer (`std:lang/lexer`) | `[]u8` | `[]Token` | the grammar |
| Parser (`std:lang/parser`) | `[]Token` | `Ast` | the types |
| Checker (`src/checker`) | `Ast` | `Program`: typed AST and symbols | the target machine |
| Lowering (`src/ir/lower*.fm`) | `Program` and one symbol | `Ir_Function` | the target machine |
| IR interpreter | `Ir_Function` and arguments | `Ct_Value` | the syntax of the language |
| Release passes (`src/ir/opt_*.fm`) | `Ir_Function` | `Ir_Function` | the syntax of the language |
| x64 and WASM selection | `Ir_Function` | `Byte_Buffer` and patches | the syntax of the language |
| Container writers (`elf_obj`, `coff_obj`, `pe`, `modus`, `.wasm`) | code buffers and symbols | `[]u8` | the instructions |

The names are the types of today: `Token` (`library/lang/lexer/lexer.fm`), `Ast` (`library/lang/parser/parser.fm`), `Program` and `Ct_Value` (`src/checker/program.fm`), `Ir_Function` (`src/ir/ir.fm`), `Byte_Buffer` (`Codegen.code`, `src/codegen/state.fm`).

### Step 2, first round

- **`Intrinsic`** (`ir/ir.fm`) is one IR operation for each machine instruction with fixed registers: `syscall`, the atomic read-modify-write forms, `mfence`, `pause` and `rdtsc`. The allocator treats it as a call, so its arguments go through the parallel moves of a call (`ssa_emit_intrinsic`). The atomic forms use only rax, rcx, rdx and r11, which are caller-saved under SysV and Win64. An atomic load is a volatile `Load`; an atomic store is a volatile `Store`, then a `Fence` when its order is `.Seq_Cst` or no known constant. A plain x86 store is a release, and no pass moves an access across a volatile store, so a relaxed or a release store is the `mov` alone: in a loop of release stores, the `mfence` after each one cost 45 cycles, the store alone 0.6 (2026-12-10, `--release`, the least of 10 runs on one core).
- **`Context_Address`** is the value of r15. The lowering sets `uses_context`, so the allocator keeps r15.
- **Arguments** map by position and by name, run in the order of the source, then the defaults run in parameter order, each in the file of its declaration. `#caller_location` and variadic parameters still refuse.
- **A direct call can have a separate call signature.** A typed procedure constant binds arguments from the checked callee expression. The resolved procedure symbol supplies the ABI and the call target.
- **`return f()`** forwards a multi-value call when the two tuples have the same field types at the same offsets (`tuple_layout_equal`).

The round found three faults of the IR path that the AST fallback had hidden, each with a test:

- The cycle breaker of `ssa_emit_parallel_reg_moves` took rax, or any register that a done move had written. It now takes a register that no move writes and no pending move reads.
- `lower_binary` folded a comparison of two float constants in the type of its result, so on their bits: `NaN == NaN` was true (`tests/float_nan_constant_fold.fm`).
- The jump threading of `opt_cfg_cleanup` cleared the replacement of a value that a fold had already replaced, so its uses read a value with no definition (`tests/cfg_thread_keeps_replacement.fm`).

### Step 2, second round

- **Calls through a procedure value**: the checker records the symbol of the called identifier on a call node, so a local gives `LOCAL_SYMBOL_BASE + lid` and a global variable its symbol. `call_is_indirect` sends both to `lower_indirect_call_into`.
- **Conversions written as a call** between types with one base (`Writer(stream)` for `Writer :: distinct Stream`, `string` of an untyped string) copy the value.
- **`compare_exchange`** writes `(old, ok)`; `ok` is `old == expected`, which is exactly when `cmpxchg` succeeds.
- **`#secure x = v`** lowers as usual, then each memory write that it made becomes volatile. SROA keeps a slot with a volatile `Zero` in memory. A target local lives in memory, as in the AST backend: the pre-scan of the lowering marks it as address-taken, so it has a slot to clear.
- **The report names the node kind** (`parser.node_kind_name`), and `formula ir` shows constants and slots in place.

Two more faults of the IR path, each with a test:

- `opt_devirtualize_calls` turned a call through a procedure value into a direct call even when `transmute` had given the value another signature, so the call took the ABI of the target. It now requires equal signatures (`proc_signatures_equal`) (`tests/devirtualize_keeps_call_signature.fm`).
- The register allocator started the interval of a `Parameter` at its place in the entry block. The prologue moves every parameter on entry, so two parameters could share a register when the lowering read one after a copy of another. Parameters now start at the entry, as a `Phi` starts at its block (`tests/parameters_live_from_entry.fm`).

Vectors have their own design and their measures in [ir_vectors.md](ir_vectors.md); after them the tests have 1,093 of 13,243 procedures on the AST backend and the compiler 105 of 2,478.

The causes that remained after the second round needed design, not a missing case: vectors with 8- and 16-bit lanes (`#simd[16]u8`, which `ir_type_from_checker` refuses: SSE2 has no byte multiply or shift, and the hot loops of `std:strings` and `std:text/utf8` use them), `any`, the `bit_set[int]` that `simd_extract_msbs` returns, `static` locals, `push_context`, `#caller_location` and variadic parameters.

### Measures after the second round (2026-12-09)

The base is c213697 (`build/base/build/b3`, a release build of that commit), the new compiler is the second round with the changes below. The machine is the Xeon E-2388G of [speed_budget.md](speed_budget.md).

**Code.** Each Formula program of `benchmarks/`, built in release mode by both compilers, gives the same output. The figure is the least `cycles:u` of 9 runs, pinned to core 5, the two binaries taken in turn (`perf stat`). The geometric mean falls by 1.0%.

| Benchmark | Base (M cycles) | New (M cycles) | Change | Same output |
|---|---|---|---|---|
| aosoa_particles | 135.7 | 134.4 | -0.9% | yes |
| bfs | 1218.4 | 1249.3 | 2.5% | yes |
| bigint_mul | 139.4 | 131.5 | -5.7% | yes |
| bitfield_packet | 207.0 | 206.9 | -0.0% | yes |
| bitpack | 253.8 | 256.6 | 1.1% | yes |
| cfg_dfa | 541.6 | 535.4 | -1.1% | yes |
| chacha20 | 715.1 | 715.4 | 0.1% | yes |
| ecs_soa | 251.7 | 251.1 | -0.2% | yes |
| expr_vm | 147.2 | 144.5 | -1.8% | yes |
| fannkuch | 718.4 | 717.1 | -0.2% | yes |
| graph_dijkstra | 498.2 | 497.4 | -0.2% | yes |
| hash | 536.8 | 531.4 | -1.0% | yes |
| interp | 1681.7 | 1682.0 | 0.0% | yes |
| json_scan | 206.7 | 206.6 | -0.0% | yes |
| knucleotide | 1182.8 | 1067.5 | -9.7% | yes |
| lz | 786.0 | 756.8 | -3.7% | yes |
| mandelbrot | 775.7 | 775.4 | -0.0% | yes |
| matmul | 126.9 | 127.0 | 0.0% | yes |
| nbody | 1007.5 | 1007.9 | 0.0% | yes |
| nqueens | 669.9 | 669.5 | -0.1% | yes |
| ray_bvh | 757.7 | 763.1 | 0.7% | yes |
| regpressure | 864.1 | 863.0 | -0.1% | yes |
| rel_tree_walk | 1193.0 | 1194.3 | 0.1% | yes |
| sha256 | 1171.4 | 1154.2 | -1.5% | yes |
| simd_scan | 560.2 | 558.5 | -0.3% | yes |
| slice_simd_saxpy | 257.0 | 256.3 | -0.3% | yes |
| sort | 1468.6 | 1470.0 | 0.1% | yes |
| spectral | 810.5 | 810.5 | 0.0% | yes |
| sroa_alias | 152.6 | 142.9 | -6.4% | yes |
| threaded_vm | 159.3 | 159.5 | 0.1% | yes |
| trees | 191.4 | 191.7 | 0.1% | yes |
| words | 614.1 | 593.6 | -3.3% | yes |

- **`bfs`** runs 10% fewer instructions (1,477 M against 1,646 M) with the same branch and L1 misses; it is bound by memory, and its cycles move from +0.7% to +3% between runs.
- **The first measure found two regressions, then fixed:** `bitpack` +6% and `words` +2.5%. The inlined allocation made the base of the byte loops a `Phi` (the pointer, or nil on failure), and `opt_addresses_fold` folded `[base + index]` for a byte access only on a `Slot`, `Global_Address`, `Load` or `Parameter` base. A `Phi` base folds now: `bitpack` +1.1%, `words` −3.3%.

**Compile time.** `formula measure src/driver` (174,465 lines), the least total of 7 runs:

| Mode | Threads | Base | New | Change |
|---|---|---|---|---|
| debug | 16 | 126 ms | 117 ms | −7% |
| debug | 1 | 353 ms | 322 ms | −9% |
| release | 16 | 328 ms | 354 ms | +8% |
| release | 1 | 1,749 ms | 1,815 ms | +4% |

- **Release is slower because it optimises more:** about 270 more procedures of the compiler go through the IR passes instead of the AST backend. Before two fixes it was +23% (16 threads) and +27% (1 thread).
- **`ir_op_info` took 22% of a release build** (`perf record`): a switch of 63 cases that each pass calls for each value. It is a table of `u32` now (`IR_OP_INFOS`), with the same output, byte for byte.
- **`lower_try_remove_trivial_phi` took 7.5%:** each removal scanned every Phi of the procedure for users. A Phi now carries a mark when another Phi takes it as an operand (`lower_mark_phi_user`), and an unmarked Phi skips the scan, with the same output, byte for byte.
- **Debug is faster** because the compiler itself is a release build, and more of it is optimised.
- **The 1,000,000-line corpus** compiles 3% faster in both modes (173 ms and 172 ms on 16 threads); it measures the front end, as it gives 16,896 bytes of code.
- **`formula measure --trace`** shows that one procedure on the AST backend, `check_expr`, takes 237 ms of the 341 ms of release code generation of the compiler on 16 threads: it bounds that phase.

### Step 3, first round: debug through the IR

- **`ssa_emit_procedure` runs in both modes.** Release runs `optimize_release`; debug selects the IR as lowered. A procedure that the lowering refuses still takes the AST backend, in debug as in release, until step 2 closes its cause.
- **The checks that only the debug AST backend made come from the lowering** when `release_mode` is false (`lower_debug_check`; since the review of step 4 the lowering emits them in each mode and release removes them first, "Decisions"): overlapping `#no_alias` slice parameters on entry (`lower_no_alias_checks`), and a relative pointer offset or a relative slice length that does not fit its width.
- **Large locals share frame places** in both modes ([ir_stack_slots.md](ir_stack_slots.md)). The release path had lost it: `tests/dce_stack_rodata.fm` builds its library in debug, so only debug through the IR showed it.
- **`#caller_location`, `#location()` and the address of an aggregate that no variable holds** (`ir_op_info(op).flags`) lower now; so do `slice == nil`, `any == nil` and `closure == nil`. The refusal procedures of the lowering (`lower_fail`, `lower_reject`) take `#caller_location`, so before this change each procedure that called them took the AST backend: the hot procedures of the lowering were the slowest code of the compiler.
- **One table of lines for each file.** Serial emission asks `checker.file_location_of` for locations on demand. Before parallel emission, `cg_init_line_tables` prepares the reachable files with the same lexer routine. Workers read the tables without mutation. For a missing table, they scan the source directly.
  - Only a file that holds a reachable symbol gets a table: a file with no code in the output needs no lines. Such files held 31% of the 17.7 MB that each build of `src/driver` scanned, 0.5% of a debug build (2026-12-10). A file with no table falls back to `lexer.location_of`, which gives the same place, so the output keeps each byte.
- **`formula measure` splits the generation**: `generate.lower`, `generate.optimize`, `generate.allocate`, `generate.select` and `generate.ast`, summed over the procedures; `--trace` shows the same phases under each procedure. `perf` cannot record call graphs on the measure machine (`perf_event_paranoid = 3`), so these are the call tree of the generation.

The round found four faults, each with a fix:

- `_ = aggregate` lowered to a `Load` of type `Void`. Release removed it as dead; debug emitted it and crashed in `set_fail_timeout`. `lower_expr_discard` gives an aggregate a slot, and `lower_load` refuses a `Void` load.
- `seed` typed `mp[lo:]` as a slice, as if it had a length: a field of a compound literal written with it took 16 bytes. `src/bootstrap` never ran the IR path before this step, because it builds `debug-1` in debug; from this step on, a fault of `seed` in the code of `src/ir` shows there first.
- The release IR gave each large local its own place (above).
- `selfhost_test` required the release compiler to be smaller than the debug one. Debug through the IR gives 6.23 MB instead of 8.47 MB, and release inlines and unrolls to 6.71 MB; the size is no check now ([selfhost.md](selfhost.md)).

Speed of the lowering and of the allocation, each measured with `perf stat -e instructions:u` on a debug build of the compiler on one thread:

- **The users of each Phi** (Braun et al.): removing a trivial Phi visited every Phi of the procedure; it now visits its own users.
- **The value arrays take their size from the source of the procedure** (one value for 4 bytes), so they grow once at most.
- **The liveness sets hold only the values that live across blocks.** The sets of the dataflow had one bit for each value, so their size was blocks × values: hundreds of megabytes for `check_expr`, which then failed to allocate and took the AST backend. A value used only in its own block takes its interval from its definition and its uses.
- **`count_trailing_zeros`** replaces a procedure of six tests in the walks of the sets.

### Measures after the first round of step 3 (2026-12-09)

The base is 6173f30 (the commit before this round), built in release mode; the machine is the one of the second round. `formula measure`, the least total of 5 runs:

| Input | Mode | Threads | Base | New | Change |
|---|---|---|---|---|---|
| `src/driver` (179,000 lines) | debug | 16 | 120 ms | 131 ms | +9% |
| `src/driver` | debug | 1 | 329 ms | 464 ms | +41% |
| `src/driver` | release | 16 | 360 ms | 325 ms | −10% |
| `src/driver` | release | 1 | 1,833 ms | 1,668 ms | −9% |
| corpus (1,000,000 lines) | debug | 1 | 431 ms | 373 ms | −13% |
| corpus | debug and release | 16 | 172 ms | 169 ms to 172 ms | 0% |

- **Debug is slower on one thread because it does more**: the AST backend wrote code in one walk; the IR path lowers, then allocates registers, then selects. One thread compiles `src/driver` at 386,000 lines per second, above the floor of 300,000 ([speed_budget.md](speed_budget.md)); 16 threads at 1.37 million. The first version of this round was +75% on one thread; the four changes above brought it to +41%.
- **On one thread, the generation of debug splits** into the lowering 120 ms, the allocation 102 ms, the selection 51 ms and the AST backend 13 ms. The lowering is 26% of the debug build: `ROADMAP.md` names 15% as the condition to study "the checker writes the IR".
- **Release and the check are faster** because the compiler compiles itself with fewer AST procedures: 63 of 2,500 now, against 105. `check_expr` alone was 7% of the instructions of a build.

**Code.** The 32 programs of `benchmarks/` give the same output with both compilers. Release: the same bytes for each program, and the same cycles (−0.04% geometric mean). Debug: −53.7% cycles in geometric mean, each program faster (from −3.8% for `slice_simd_saxpy` to −80.7% for `aosoa_particles`), and 16% less code: the debug code is the IR selected with the registers of the linear scan, where the AST backend kept each value in the frame.

### Step 2, third round: types and places

- **Each type with a run-time layout lowers.** A scalar is one value; any other type is its bytes in memory (`type_is_in_memory`): a slot, a parameter in memory or a return buffer. The gate that refused whole types before a body is gone, so a refusal names the operation that is missing, with its node. A `^volatile T` is a scalar, as each calling convention passes a pointer; `Atomic(T)`, `any`, a raw union, a `bit_set` or a `#simd` of a size with no IR type, and a type of zero bytes are memory, as the AST backend passes them.
- **A static local** (`@(static)`, `@(thread_local)`) is its global: its place is the `Global_Address` of `Local.static_symbol`, and its declaration does nothing at run time, as the checker gives the data its first value. A nested procedure that names the local reaches the same global.
- **A thread-local global** is a `Global_Address` too. The selector materializes each `Global_Address` through `emit_global_addr` (`ssa_materialize_gpr`), which gives the TLS address under `--emit obj`; no pass and no selector folds one into an operand of another form.
- **`any`** is `{data, id}`. A value becomes an `any` (`lower_any_box_into`) at each coercion that the checker records (`Source_File.any_temp_locals`): an lvalue gives its own address (the prescan keeps the variable in memory), another value goes first into its temporary. The `id` is the `Type_Id` of the concrete type, as `typeid_of` gives it.
- **A local whose address a body takes lives in a slot**: the pre-scan of the body (`lower_prescan_visit`) marks each local under `&`, under a slice of an array, under a `using`, in an `any` that holds it, or that a closure captures by reference. It visits each node that can hold one: a named argument and a named element of a literal (`Field_Init`) too. Until 2026-12-10 it skipped the named arguments, so `start(place = &place)` kept `place` in a register and its `&` was an internal error (the module root of modus, `tests/named_argument_places.fm`).- **A constant of a body becomes the variant of a union** that takes it (`lower_ct_value_into`): `END :: " the end"` given to `..Part`, a variable, a field or a result is the string variant with its tag. A value of the type of the union is that union, and a nil one is zeros; a constant 0 of a variant is that variant, not nil. Until 2026-12-10 a constant of a body that a union took was an internal error, which the module probe of modus met (`tests/union_constant_variants.fm`).- **A variadic parameter** (`..T`) gets a buffer in a slot, one element for each positional argument from the parameter on, and the argument is the slice of them; `..s` passes the slice `s`, and no element gives a nil slice. Named arguments can follow. The elements run in the order of the source with the other arguments, as each argument does since the first round. Refused: the order of the AST backend (the other arguments first, then the elements), which no rule of the language states.
- **`Atomic(T)`**: `=` is a volatile store then a fence (sequentially consistent, as `.store()`); `op=` is one atomic read-modify-write: a locked instruction for `+= -= &= |= ~=`, a loop of compare-exchange on a slot for the others; a read of an `Atomic(T)` as a value is a volatile load. The AST backend wrote `op=` as a plain read, operation and write.
- **Volatile**: a read or a write of a place through a `^volatile T` or a `[^]volatile T` (`lower_place_is_volatile`) is a volatile `Load` or `Store`; an assignment to such a place marks each write that it makes and the read of `op=`, as `#secure` does (`lower_volatile_assignment`). `volatile_load` of an aggregate reads it with volatile loads of 8, 4, 2 or 1 bytes, in order; `volatile_store` marks each write. Refused: a volatile `Copy`, which a pass could split or forward.
- **Enumerated arrays** (`[Enum]T`): an index is the value minus the least member (`array_low`), then the bounds check of an array; a keyed literal (`.Red = 1`) and `for v, k in` count from the least member too. The AST backend left out the bounds check when the least member is not 0.
- **`#reverse for`** over a slice or an array counts down from the last index; the key of a typed index counts with it.
- **`using`**: a field that `using` reaches through pointers follows each pointer that the checker records (`Field_Info.deref_first`), then adds its offset (`lower_field_address`); an identifier that a `using` local or parameter brings into scope is that field of the local.
- **Unions**: `u.(T)` and `m.?` trap unless the union holds the variant, then read the payload at offset 0; the forms with `ok` write `(T, bool)` and `&u.(T)` with `ok` writes `(^T, bool)`. The tag to test is on the node (`node_symbols`), or the tag of the asserted type; a union with no tag holds its variant when it is `#no_nil`, else when its pointer is not nil. `u == nil` tests the tag (the pointer for a union with no tag). A value of a variant becomes a union with no tag as its payload alone.
- **A `bit_set` of 16 bytes** is two words in memory, bits 0 to 63 then 64 to 127 (`lower_wide_set`): its literal, `~`, the set operators, `op=`, `in`, the comparisons, `card`, `.first` and `.last` work on the two words. **A `bit_field` of 16 bytes** reads and writes a field in its word, and joins the two parts of a field that crosses the words.
- **`transmute` to a type in memory** copies the bytes of a value of the same size; `{}` is the zero value of any type; a constant string as a `cstring` is the address of its bytes in read-only data, which end with a NUL. Two `cstring` values compare their bytes, not their pointers ([ir_expressions.md](ir_expressions.md)).
- **The literal of an anonymous procedure** keeps one symbol when the checker sees it twice (the arguments of a polymorphic call, a `#run`): the second symbol had no caller, and the last check of the body gave the nodes the locals of the other one.

### Step 2, conventions, the startup and `--no-simd`

- **Each calling convention that the checker accepts goes through the IR**, the custom `#abi(...)` descriptors, the return kinds and the Win64 aggregates of 1, 2, 4 or 8 bytes with them. The selector reads the descriptors; the allocator takes the registers that each call destroys from the descriptor of its callee ([../features/calling_conventions.md](../features/calling_conventions.md), "Selection in the IR").
- **A foreign procedure** is a direct call to its stub, and its address is the address of the stub, as for any procedure. **A C variadic call** takes the promotions of C in the lowering and the variadic rule of its convention in the selector. A call takes up to 64 arguments.
- **An `@(init)` procedure** is a procedure like any other: the startup calls it.
- **The startup is IR at the start of the entry procedure** (`ir.Lower_Startup`): the initializers of the reachable globals, the defaults of the context, then the calls of the `@(init)` procedures, the imported modules first. The entry takes the C convention for the arguments of the program. Before block 0 the selector writes only the machine state that no source expression gives: the table of type information, and r15 pointed at the default context record, now before the global initializers. The `main` wrapper of `--emit obj` stays machine code of its container writer; the `main` that it calls runs the same startup.
- **A temporary of the startup has static storage.** A global can point into it: the backing array of a slice literal, an enumerated-array literal, the bytes of `#load`, an address taken during the initialization. Under `--emit obj` the C runtime runs `atexit` handlers and other threads after `main` returns, so the bytes must outlive the frame of the entry. The lowering marks each slot that the startup makes (`FLAG_SLOT_STATIC`). The slot layout gives each of them a place of its own in one block of zeroed writable data (`static_slot_bytes`), and the selector writes the address of such a slot RIP-relative, as the block plus its offset. Only the entry extends the data section during selection. Each worker starts with the same data size. The ordered merge takes the final size from the worker that emitted the entry. A retry uses the original size on the main thread. The other slots of the entry, and the slots of each other procedure, keep their places in the frame.
- **Refused: a temporary in the frame of the entry**, the first form of this round: the frame dies when `main` returns (`tests/startup_temporaries_static.fm`). **Refused: a startup procedure of its own with a static frame**: the entry would call it before its body with a convention for that one call, where one flag on the slots of the startup does the same.
- **An initializer that the lowering refuses sends the entry to the AST backend**, and the report names its construct: in the tests, slice and enumerated-array literals and `#load` in a global, the constructs of other rounds.
- **`--no-simd` is a flag of the passes and of the selection**: no vectorisation, a block copy through `rep movsb` (the allocator keeps rsi and rdi free there), a block zero through rax, and an XMM register only for a float or a vector of the source. The prologue stores only the float argument registers that hold parameters.

The round found two faults of the IR path, each with a test:

- A builtin with an untyped integer result (`size_of`, `align_of`, `len`) gave a 64-bit value whatever type the checker gave the call, so a store of `align_of(T)` into a `u16` field wrote 8 bytes (`tests/builtin_untyped_integer_width.fm`). The entry, now with a frame, lost its saved rbp to it.
- A Win64 procedure kept its floats in xmm6 to xmm15 across a call to a SysV procedure (`tests/call_clobbers_follow_the_callee.fm`).

The tests had 1,006 procedures on the AST backend in each mode before this round, 118 of them at its sites; after it, 898, and none at its sites. Eight entries now refuse a global initializer instead. The compiler has 47 of 2,524 procedures on the AST backend, against 51. Under `--no-simd`, 4 test files fail instead of 55 (debug) and 52 (release), each from a procedure that still takes the AST backend.

### Step 2, expressions

The expressions that took the AST backend for want of a form (the equality of aggregates, the order of strings, element-wise operators, `#soa` values, slice literals, the intrinsics with several results) are in [ir_expressions.md](ir_expressions.md).

After this round, the tests have 30 procedures on the AST backend in each mode, against 146 with the rounds above; the count adds the report of each test file, so a library procedure counts once for each file that uses it. The compiler has 1 of 2,671, against 3. The causes that remain:

- **A 128-bit shift by a `u128` count** (`u128(1) << u128(bit)` in `format_bit_set_body` of `std:format`): 14 of the 30, one for each file that formats a `bit_set`.
- **A selector that compile-time execution left with a compile-time symbol** (`node_sym_is_ct`), whose value is a pointer, which `lower_ct_value_scalar` does not take: 4, only in files that also run the procedure with `#run`.
- **The builtins and conversions of a vector with no IR type** ([ir_vectors.md](ir_vectors.md)): `simd_shuffle`, `simd_shl`, `simd_shr`, `simd_clamp`, `simd_saturating_add`, `select`, a lane conversion: 10.
- **An enumeration member of a `u128` type** as a value, and **a return list that spreads the results of a call** after another value (`return nil, failed_pair(...)`): 1 each.
- **In the compiler, a constant of a conversion from another module** (`CONTEXT_ASSERT_PROC_OFF :: i32(checker.CONTEXT_OFFSET_ASSERT)`), which has no IR type at its use.

### Step 2, the last refusals

Each cause above is closed, and so are the causes that the measure could not see: a test runs only the procedures that its harness reaches, so a procedure that no `// run:` line calls never reached the code generation.

- **The measure sees every procedure.** `formula --no-fallback code <file>` compiles each procedure of the file, reachable or not, and reports each refusal; `--no-fallback` also reaches the workspaces that a build program compiles (`examples/*/build.fm`, `tools/formulatool/build.fm`), which it did not before.
- **The constructs** ([ir_expressions.md](ir_expressions.md), [ir_vectors.md](ir_vectors.md)): a shift by a 128-bit count; an enumeration of 16 bytes as its 128-bit integer; a return list that spreads the results of a call; each SIMD builtin and each lane conversion on any `#simd` type, one lane form for both sizes; `reduce(op, v)`; the instructions of a kernel as `Intrinsic` operations; a call of a `base:compiler` procedure as a trap; a constant string or the bytes of a `#load` as a `[]u8`.
- **Two causes were faults of the checker, not of the lowering.** A selector `a.b.c` read the field number of `a.b` as a symbol number, and when that symbol was a constant of `#run` with an aggregate value, `c` became an element of that constant (`check_expr`, the selector of a field). `CONTEXT_ASSERT_PROC_OFF` named `checker` in a file that does not import it: the constant had no value, the check said nothing, and the AST backend read the handler of each assertion at offset 0 of the context. `check_const_module_selectors` now reports the name, and the file imports the module.
- **A conversion of a vector to a scalar** (`int(v)`) is an error of the check: it has no lane meaning, and the AST backend gave neither a lane nor the bits.

The round found these faults, each with a test:

- The instructions of a kernel gave no instruction in any path. A process can run only `x86_clflush` of them (`tests/intrinsics_kernel.fm`, `flushed`); the check of the others waits for patterns on the output of `formula ir` ([tests_as_code.md](tests_as_code.md)).
- `cast(F4)ints` between two vectors of 16 bytes kept the bits of the lanes in the IR (`tests/vectors.fm`, `converted_lanes`).
- `simd_extract_msbs` of an 8-byte vector gave other bits in the AST backend (`tests/vectors_in_memory.fm`, `lane_bits`).
- A shift by `1 << 64 | 3` shifted by 3 (`tests/shift_wide_count.fm`); an enumerated array over a 16-byte enumeration checked the low word of the index only (`tests/wide_enumeration.fm`).
- A call of `base:compiler` in compiled code did nothing (`tests/compiler_procedures_trap.fm`).
- `tests/comptime_const_struct_and_load.fm` had no `// run:` line, so its `main` never ran.

The measure on 2026-12-09, procedures on the AST backend with `--no-fallback`, in each of debug and release (the same counts):

| Input | Before | After |
|---|---|---|
| `tests/*.fm` and `tests/language/*.fm`, the procedures that a test run reaches | 30 | 0 |
| The same files, each procedure (`formula code`) | 80 | 0 |
| The same test runs with `--no-simd` | 32 | 0 |
| `src/driver`, for Linux, `--target windows`, `--no-simd` and `--emit obj` | 1 in each form | 0 |
| `tools/formulatool/build.fm` and the programs of `examples/` that build, in the same four forms | 9 in each form: `format_bit_set_body` in 5 programs, 4 procedures of `modus_boot` | 0 |

The live `--impure` run of `examples/visualiser` stops with `SIGILL` before and after this round; its workspace callbacks wait for the hooks of a native `#run` (`tools/formulatool`, `visualiser_test`, checks it with `check` only).

### Step 4: one code generator

- **`emit_procedure` (`codegen/parallel.fm`) is the one seam.** An `#asm` procedure goes to `asm.fm`; every other procedure, closure thunks with them, goes to `ssa_emit_procedure`. A refusal leaves no code and records its `Lower_Failure` in `Codegen.refusal`; a worker keeps it with its task, and the merge reports it on the main thread in symbol order (`procedure_refusal_report`), so the report is the same for each thread count. Then the build fails. The form is the one of the other internal errors of the compiler (`driver_assertion_failed`), the line of the compiler first; here, the first gap below before its fix:

```
formula internal error (src/ir/lower_expr.fm:2634): procedure `main` cannot be compiled at long_fill.fm:4:15 Expr_Int `a: [100]u8 = 7`
```

- **The node and its file go together.** `Lowerer.current_file` is set with `current_node`: a default argument, an `#expand` body or an `#insert` lowers in another file and returns, and the first report took the node of one file in another, then indexed past its end.
- **Deleted**: `codegen/ast_proc.fm`, `ast_call.fm`, `ast_stmt.fm`, `ast_expr.fm`, `optimize.fm`, `sroa.fm`, `regalloc.fm`, `float_opt.fm` and `simd_opt.fm` (23,793 lines). Then each procedure, type, constant and field that only they used, found by the references of each declaration until none was left: 127 declarations and 48 of the 98 fields of `Codegen` (the statement walk, the register allocation, the GVN, LICM, inlining and folding of the AST), the peephole and the branch tracker of `Byte_Buffer` (13 of its 18 fields), which the selector of the IR turned off, the cache of float constants, the stack-slot colouring of the AST (`color_proc_stack_slots`), and the helpers of `state.fm`, `encoder.fm`, `x64_opcodes.fm`, `abi.fm` and `workspace_img.fm`. The checker no longer lays out a frame for that backend (`Symbol_Info.frame_size`, `Local_Info.stack_offset`, the local `__ctx_slot` of each `push_context`), and `formula ir` no longer prints it.
- **Moved**: the reachability walk to `codegen/reachability.fm`; the writer of executables (`compile_to_elf`, `compile_to_pe`, `compile_executable`) to `codegen/executable.fm`; the bounds stubs and `emit_store_eightbyte_from_gpr` to `codegen/ssa_emit.fm`, their one user; `REG_NONE` to `encoder.fm`; the `pshufd` mask to `x64_opcodes.fm`.
- **Removed**: `--no-fallback`, `Program.no_fallback`, the counts of procedures on each path, and the `ast` phase and trace category of `formula measure`.
- **The IR path writes the same bytes.** The compiler before this step and the new one compile the sources of the old compiler to the same bytes, in debug and in release. The peephole was on only outside the selector (the helper that compares strings, the frame of an `#asm` procedure, the export thunks of Modus), and changed no byte on that input.

The measure of steps 1 and 2 saw only the procedures of the tests, of the compiler and of the examples. The AST backend also took constructs that none of them holds, with no report; after the deletion each was an internal error. A wider scan found them: `formula code` (each procedure, reachable or not) over each module of `library/`, each file of `tests/compiler` and `benchmarks/`, the battery of `selfhost_test` and the benchmark programs, in both modes. Each now lowers, with a test:

- **An array from one scalar past 64 elements, an enumerated array, nested arrays** (`a: [100]u8 = 7`): a loop past 64 leaves (`lower_fill_loop`); a scalar fills each leaf of nested arrays, as the checker types it. The AST backend wrote only some of the elements of nested arrays (`tests/array_fill_scalar.fm`).
- **A call of a `base:compiler` procedure on one side of `&&`, `||` or a ternary** (`len(bytes) > 0 && compiler.output_write(...)` in `std:binary/elf` and `std:binary/pe`): the call is a trap, so the join has one predecessor and takes the value of the path that reaches it (`tests/compiler_procedures_trap.fm`).
- **A 128-bit integer to a float** (`f64(x)`, `cast(f32)x`): the steps of the old code, so each value keeps its bits (`lower_i128_to_float`, `tests/int128_to_float.fm`).
- **`#insert` as an expression**: it lowers in the file of its generated text (`lower_inserted_expression`, `tests/insert_expression.fm`).
- **`*=` on a vector with no packed product** (8-bit or 64-bit lanes, 32-bit lanes without AVX2): each lane through a slot, as the binary `*` (`lower_vector_lanes_combine`, `tests/vector_compound_lanes.fm`).
- **The address of a value that no variable holds**: an index or a slice of a string constant, local, global or of another module (`DIGITS[i]`), of a slice expression or of a string literal, gets a slot (`lower_value_slot`); a multi-pointer to `#soa` arrays slices as any multi-pointer (`tests/constant_places.fm`, `benchmarks/aosoa_particles`).

After them the scan gives no internal error, and the benchmarks and the battery give the output of the old compiler. A construct that no scanned file holds can still be an internal error: it names itself, where the old backend took it in silence.

**Left open**: the exit of the plan. `src/codegen` still reads `Ast` node kinds outside `asm.fm`: the reachability walk (`reachability.fm`), the static data of globals for `--emit obj` and workspaces (`write_const_expr_into` in `state.fm`), the weight of a procedure for the schedule (`estimate_proc_work`), `rtti.fm`, and WASM. The lowering knows the calls and the addresses that a procedure takes, so reachability can come from the IR; that is a step of its own.

### Measures of step 4 (2026-12-09)

The base is ad615b5, the commit before this step: `build/base_rel`, its release compiler, and the fixed point of the same sources built by itself. The new compiler is the fixed point of this step. The machine is the Xeon E-2388G of [speed_budget.md](speed_budget.md); other jobs ran on it, so two runs of one build differ by up to 7%.

- **Code.** The sources of the compiler lose 24,641 lines (113,934 to 89,293), and `src/codegen` half of its lines (48,811 to 24,076). The compiler loses 17% of its bytes: 6,104,912 to 5,032,928 in debug, 6,858,576 to 5,676,000 in release.
- **Compile time** of `src/driver`, each compiler on its own sources, the least wall time of 9 runs:

| Mode | Threads | Base | New | Change |
|---|---|---|---|---|
| debug | 1 | 479 ms | 391 ms | −18% |
| debug | 16 | 145 ms | 120 ms | −17% |
| release | 1 | 1,901 ms | 1,543 ms | −19% |
| release | 16 | 368 ms | 318 ms | −14% |

- **The gain is the smaller input.** On the same sources the two compilers take the same time, within the noise (−7% to +3% between runs; `formula measure` 417 ms and 415 ms): they run the same IR path.
- **`formula measure src/driver`**, debug, one thread, the least total of 7 runs. One thread compiles the compiler at 387,000 lines per second, above the floor of 300,000:

| Phase | Base | New | Change |
|---|---|---|---|
| Lines | 185,149 | 160,501 | −13% |
| Load | 63.1 ms | 52.9 ms | −16% |
| Check | 97.6 ms | 80.1 ms | −18% |
| Generate | 344.2 ms | 281.6 ms | −18% |
| `generate.lower` | 139.5 ms | 113.4 ms | −19% |
| `generate.allocate` | 115.6 ms | 95.7 ms | −17% |
| `generate.select` | 61.8 ms | 49.8 ms | −19% |
| Total | 505.1 ms | 414.8 ms | −18% |

### The review of step 4: the lowering

An external review of step 4 found these faults of the lowering; each has a test that fails with the compiler before the round and passes after it, in each mode:

- **Capacities of the lowering were internal errors on valid programs**: 65 live defers, 65 pushes of the context or `context =`, 33 nested loops, 17 names in one declaration, 17 nested `#expand` bodies, 9 nested `#threaded switch`, 5 nested `#soa` references, a `#soa` record of 33 fields, 1,025 locals (`tests/lowering_capacity.fm`). The checker dropped each name past the 512th of a procedure, so a later use was an undeclared identifier (`tests/checker_many_locals.fm`).
- **Four traps called no handler and gave no place**: `u.(T)`, `m.?`, `unreachable()` and an integer division ended with `SIGILL` or `SIGFPE` (`tests/trap_reports.fm`, `tests/division_checks.fm`). `d /= 0` and `d %= 0` passed the check, where `d / 0` did not (`tests/error_division_assign_zero.fm`).

The review round after it closed the limits outside the lowering, each with a test that fails with the compiler before it and passes after it, in each mode:

- **The checker and the selector cut parameters**: the checker kept 64 parameters and 32 results of a signature (`MAX_PROC_PARAMS`, `MAX_PROC_RETURNS`) with no error, and the selector planned 64 parameters in `[64]` arrays. Their lists now grow in the arena (`signature_fields_grow`, `parameter_marks`, `ssa_param_locs`; `tests/many_parameters.fm`). A polymorphic procedure, an `#expand` procedure and a target of `#bake_arguments` keep a mask of 32 bits of their parameters, so past 32 a use is an error at the declaration.
- **The passes read 260 operands of a value** (`IR_MAX_OPERANDS`): `ir_visit_value_operands` dropped the rest with no error, so a call of 300 computed arguments, and in release the phi after a `switch` of 300 cases, lost the uses past 260 and gave a wrong result. A pass now sizes its buffer of operands once, from the longest list of the function (`ir_operand_buffer`), and a longer buffer comes from the arena of the function (`tests/many_operands.fm`).
- **The debug checks trapped with no report** ("The trap messages come from the IR").

The frame holds the usual counts of these lists, and only the code past them uses the arena, in a cold procedure. The first form of the round cost 2% of the instructions of a debug build of `src/driver` and 3.9% of a release build. Most of it came from the operand visit, which the passes call for each value. A slice result, a pointer to the count, a test of the count in the caller and a test of the capacity in the visit each cost between 0.2% and 2%. A slice and a pair of results go through the frame of the caller, a call in the visit makes it save its arguments, and the release allocator keeps each extra value of a hot loop in the frame. So the visit writes to a buffer and has no test. The pass takes its buffer before its loops, and `ir_list_add` asserts that no list outgrows a buffer that a pass holds (`operand_buffer_limit`). A pass releases its buffer (`ir_operand_buffer_end`) before it makes a list that can be longer, as the phis of `opt_sroa` and of the splice of `opt_fold_cfg` are. The same rule applies to the checker: a growing list of a signature starts in the frame and goes to the arena at its first entry past it (`signature_fields_grow`), and a call reads its context rule from the `Body_Checker` (`context_absent`) before it looks at the callee.

Left open: the 512 locals of the interpreter of `#run` (`CT_MAX_LOCALS`, step 5), its 32 arguments of a call (`CT_MAX_CALL_ARGS`), and the WASM selector, which reads the AST (step 6): a call of more than 64 arguments is an internal error there.

## The call tree

The work changes what is behind two seams. Each step of the plan changes one seam, so a fault is under one node of this tree.

```
emit_all_procedures (codegen/parallel.fm)            workers, merge in symbol order
├─ emit_procedures_serial                            one thread, symbol order
└─ emit_procedure ─▶ ssa_emit_procedure              ★ seam 1: a procedure to machine code
   ├─ ir.lower_procedure ─▶ (Ir_Function, Lower_Failure)
   ├─ [release] ir.optimize_release
   ├─ ir.x64_allocate                                the same allocator in both modes
   └─ ssa_emit_*: prologue, blocks, calls, traps, epilogue for each ABI
   refused ─▶ an internal error, reported in symbol order (procedure_refusal_report)

checker: #run and a constant with a call ─▶ program.evaluate   ★ seam 2 (step 5)
├─ const_eval: literals and operators, in the checker
└─ compile_time_evaluate (ir/interpret.fm)
   ├─ ir.lower_procedure on demand, cached by symbol
   └─ interpret_function: one case for each Ir_Op; virtual addresses; bounded steps

compile_to_wasm ─▶ wasm_compile_function             (step 6)
├─ ir.lower_procedure, [release] ir.optimize_release
├─ wasm_structure: stackifier on the CFG
└─ wasm_emit_function ─▶ wasm_enc.fm
```

- **`Program.evaluate` is a procedure value that the driver sets.** `ir` imports `checker`, so the checker cannot call `ir` directly.
- **`const_eval` stays in the checker.** A constant such as `4 * 1024` must not pay a lowering.

## WebAssembly label stack

The reducible CFG emitter keeps one stack entry per open WebAssembly control frame that can enclose an SSA edge.
Anonymous entries count toward relative branch depth, even when they have no SSA destination.
A dense switch opens one frame per table entry plus one for the default.
Many entries can share one SSA destination, so the stack grows with the open frames instead of the SSA block count.
The irreducible dispatcher computes branch depths from its fixed nesting and does not use this stack.

A loop label encloses the entire dominator subtree of its header, including the header's forward merge children.
A merge child can lead back to the header, so closing the loop before that child makes a valid back edge unrepresentable.
A branch to an enclosing forward block can leave the loop directly.

## Decisions

- When dead code elimination follows folding, resolve replacements while marking live inputs. The sweep already removes discarded instructions. No later pass needs the operands of dead values. If scratch allocation fails, resolve the whole function before continuing without elimination.
- Folding ends with a complete sweep. Only repeat it after a later rewrite. Vectorization and pairing create values on every successful rewrite, so their existing value epoch distinguishes a rewrite from a failed match.

For signed division by two, an arithmetic shift alone rounds negative odd numbers down.
If the dividend is a product of two integers that differ by an odd constant, one factor is even.
The low bit stays zero even when the product wraps. The shift then gives the exact quotient.
Prove this in the shared IR so each backend can omit the rounding correction.

- **The lowering is the only reader of the typed AST after the checker.** A pass, a selector or the interpreter that reads an AST node kind is a fault.
- **No fallback.** If the lowering or the selection cannot handle a procedure, the compile fails with an internal error that names the procedure and the construct. A silent second path is what this design removes.
- **Debug is the release pipeline with no pass.** The two modes differ only in the passes, as [compiler_architecture.md](compiler_architecture.md), "The two modes", says. A simpler allocator for debug is a choice for a measure: the debug code of step 3 runs twice as fast as the code of the AST backend because it has the allocator of release.
- **The lowering does not read the mode.** It gives the same `Ir_Function` in each mode, so `#run` (step 5) and each target read one IR. A check that only debug keeps (`lower_debug_check`: overlapping `#no_alias` slices, a relative pointer or a relative slice length past its width) marks its `Trap` with `FLAG_TRAP_DEBUG`, and the first pass of release (`opt_debug_checks_remove`, also on each callee that the inliner lowers) turns the branch to it into a jump; phase A removes the rest. The compiler gives the same bytes for `src/driver` and for the tests with such checks before and after this change, in each mode. Since the review round after step 4, a debug check reports as the checks of each mode do ("The trap messages come from the IR"); its report holds r15 through `debug_checks_use_context`, not `uses_context`, which release clears with the checks, so the release bytes of `src/driver` stay the same. Refused: a `Check` operation with no branch, emitted as a stub after the body: one block fewer, but the debug code changes for no gain. `target.DEBUG` in `library/memory/allocator.fm` stays: it is a property of the program, not of the lowering.
- **`--no-simd` is a flag of the passes and of the selection.** It forbids vector instructions. It does not choose a backend.
- **Each calling convention goes through the IR**: SysV, Win64, the stack ABI, the indirect return, the entry procedure and the Modus exports ([../features/calling_conventions.md](../features/calling_conventions.md)). `Abi_Descriptor` stays the one source of truth.
- **`#run` interprets the IR.** The interpreter keeps the properties of [../features/metaprogramming.md](../features/metaprogramming.md), "The interpreter": its own arena, virtual addresses (memory at `1 << 32`, rodata at `2 << 32`, data at `3 << 32`, procedure `i` at `(4 << 32) + 16 i`), bounded steps and depth, and the procedures of `base:compiler`. Only the reader of the program changes. Its frames are a list in its arena, so a recursion of compile-time code is bounded by memory, not by the stack of the thread: this removes the limit of 151 nested calls of the interpreter of the AST (`CT_MAX_DEPTH`, [../features/metaprogramming.md](../features/metaprogramming.md), "Its frames are on the stack").
- **The native `#run` of `--impure` goes through the x64 selection of the same IR.** It stays opt-in.
- **WASM is a second selector of the IR.** Its structured control flow comes from a stackifier on the CFG of the IR ("Beyond Relooper", Ramsey, 2022). The selector stays a selector: it does not lower a construct of the language.
  - A boolean of each size is an `i32` on the stack of WASM, as each test and each branch takes it; a `b64` is 8 bytes in memory only, read with `i64.load` and `i64.ne`, and written with `i64.extend_i32_u` (`codegen.wasm_scalar_valtype`, decided on 2026-12-11 in the AST backend, where a `b64` was an `i64` and each module with one was invalid; `tests/wasm_wide_booleans.fm`, which wabt validates and runs). The selector of the IR keeps the rule.
- **The trap messages come from the IR.** A failed check of the language calls the handler of the context with its message and its place, then traps, in each mode. `Bounds` keeps its token in `operand_c` and its file and procedure in `constants` (`trap_place`); a reported `Trap` has the same two, and its message, a `Rodata_Address`, in `operand_a`. Inlining moves the op with its place, so a check that release inlines into another procedure, even of another file, reports its own (`tests/bounds_place_inlined.fm`, `tests/trap_reports.fm`). The selector loads the address of the place, a constant `Check_Place` of the read-only data, in the cold block of the trap and calls `trap_failed` of the prelude, which calls the handler when it is not nil ([../features/context.md](../features/context.md), "The state of the compiler"). The messages: "division by zero", "the quotient of INT_MIN / -1 does not fit", "the union does not hold T" for `u.(T)`, "the union holds no value" for `m.?`, "unreachable code was reached". The checks that only debug keeps report too (`lower_debug_check`, `tests/debug_check_reports.fm`): "the #no_alias slice A overlaps B" at the declaration of the `#no_alias` parameter A, "the target is too far for a #rel(i16) offset" (or `i32`) and "the length is too large for a #rel(i16) slice" (or `i32`) at the stored value. In debug only, the reachability walk keeps `trap_failed` for a procedure with a `#no_alias` parameter and for a program with a relative type, so release keeps its outputs. A bare `Trap` (`trap()`, `panic_contextless()`) calls nothing. Each other check reports, and the lowering decides at its place whether a context is in force there (`lower_context_in_force`: a procedure of the Formula convention, or a `push_context` or a `context = value` of a procedure with no context). It marks a check with none `FLAG_CHECK_DEFAULT_CONTEXT`, on its `Bounds` or its `Trap`, which the inliner moves with the op; `assert` and `panic` read the handler from the record of the defaults (`Context_Default_Address`) instead of `r15`. The selector reads only the flag, never a convention: a check with a context calls the prelude with `r15` as it is, and a check with none first sets `r15` to the record of the defaults in its cold block ([../features/context.md](../features/context.md), "A check with no context"). In a program with no default handler (`Program.context_default_handler`: the program sets none, and its target is not Linux or Windows, whose handler of the system counts) a check with no context is a bare `Trap`, as a call of nil would be, and the walk keeps no `trap_failed` for it, so the prelude stays out of a program whose other code makes no check (the start of a Windows program, [../features/windows_availability.md](../features/windows_availability.md)); the walk keeps no `bounds_failed` for an index under `#no_bounds_check`. An optimisation never changes what a failed check says, so a program gives the same report and the same exit code in debug and in release. Decided on 2026-12-11, first: the selector read the procedure that it emitted, so in release a check of a procedure with a context, inlined into the `push_context` of a `"contextless"` procedure (the entry of a thread), stopped on a bare `ud2` with no report, and a bounds check of a `"contextless"` procedure inlined into a procedure with a context reported in release only (`tests/inlined_check_reports.fm`). The selector then read the convention of the procedure of the source of each check: on `src/driver` (613ba380) release lost 110,592 bytes of code (-1.5 %), the reports of the checks of the contextless procedures of the library (the slices of `std:strings.has_prefix`, `trim_prefix`, `index_byte`), which debug never had. Decided on 2026-12-11 by the owner, second: such a check calls the handler of the default context in each mode, and a check in the `push_context` of a procedure with no context calls the handler of that context (`tests/contextless_check_reports.fm`). `assert` and `panic` keep their call of the handler in the IR, as their message is a value. Refused: the place of the procedure that the selector emits, which gave the name of the caller and read the token in the file of the caller. Refused: a call of the handler in the IR for each check, as `panic` has it: two slots and about 15 values at each `u.(T)` and each division. Refused: a message that the selector composes, which would give the selector a rule of the language.
- **An integer division checks its divisor in each mode** (decision of the owner, 2026-12-09; [../features/language.md](../features/language.md), "Semantics"). `lower_checked_division` tests a divisor that is not a constant against 0, and for a signed type against -1, then the dividend against the least value only on that path, so the usual path pays one compare and a predicted branch. The selector then emits `idiv` with no guard of its own: the guard that wrapped `INT_MIN / -1` is gone. A constant divisor other than 0 and -1 gives no check, which `formulatool test` reads in the IR of `divide_by_constant` (`tests/division_checks.fm`).
- **The lowering has no capacity limit.** Its stacks (loops, defers and restores of the context, `#expand` frames, threaded switches, `#soa` references, scoped slots) and its lists (the names of a declaration, the arguments of a call, the locals of a procedure) grow in the arena of the procedure (`collections.Stack`, `lower_push`), so a refusal is a fault of the compiler, never a size of the program (`tests/lowering_capacity.fm`). A pointer into a stack is not kept across a lowering that can push: a copy is. The checker keeps the first 512 names in scope in its record and moves them all to its arena past that (`body_binding_push`, `tests/checker_many_locals.fm`). Refused: an error of the check for each limit, which would make a limit of the compiler a rule of the language.
- **A failed lowering reads no table at NO_VALUE.** A lowering that refuses a construct goes on to the end of its form with `NO_VALUE` in place of each value that it did not make (`lower_fail`, `lower_load`), and the code generator throws the function away. So a reader of the type of a value that can be `NO_VALUE` asks `ir_value_type` (`.Void` for `NO_VALUE`), and a flag goes on a value through `lower_flag_add`, which skips it. Each table of a function is read and written under `#no_bounds_check`, so `types[NO_VALUE]` read, and `flags[NO_VALUE] |=` wrote, 4 GiB past the table.
  - Decided on 2026-12-10, from `modus_modules`: the inliner of `--release` stops the lowering of a callee at its 512th value (`INLINE_LOWER_MAX_VALUES`), so the stop falls on any place of any form. On `drawing` and `text_rendering` of modus it fell on the load of the failure flag of `or_return` (`lower_failure_is_success`), and the compiler stopped with SIGSEGV.
  - The hidden flag `--lowering-sweep` lowers each procedure whole once to count its values, then once with each cap below that count, before its real lowering (`lower_sweep`). So one compile stops each lowering at each place of each form, as the inliner can.
    - A procedure of n values costs about n * n / 2 values: a test of the compiler, not a build.
    - The results are thrown away, so a sweep gives the same program.
  - Before the fix, a sweep of the first 300 caps of `src/driver` and of the first 100 of `tests/` found two places that crashed:
    - the load of `or_return` above;
    - the column pointers of a loop on `#soa` (`lower_stmt_for_soa`), whose `flags[NO_VALUE] |=` wrote 4 GiB past the table.
  - After it, the full sweep passes, with each cap of each procedure:
    - `src/driver`: 58 s in debug and 53 s in release;
    - `tests/` (507 passed): 5 min in debug and 8 min in release.
  - `tests/lowering_stops.fm` builds one program of these forms with `--lowering-sweep`, in each mode: one compiler for each mode, 0.2 s on Linux and 0.3 s under Wine. Refused: its first form, one compiler for each cap (`--lowering-values N`, 188 compilers), took 8 s on Linux and passed the bound of 120 s on the Windows runner of CI, where a process costs far more.
  - Refused: a test in each reader, at each of the 190 places that return `NO_VALUE`: the two accessors hold the rule, and the sweep finds a place that breaks it.
- **One writer of the results of `return`** (`lower_return_results`) serves a procedure and an `#expand` frame: a scalar in a register or in the slot of the frame, a record in the return buffer, a 128-bit pair, the bare `return` of named results, the tuple of a call and the spread of a call (`tests/return_forms.fm`). Each caller keeps its exit: the sync of the named results, the defers and `Return`; or the defers and the jump out of the expansion.

## Subtleties

- SROA reads reachability and loop membership. An acyclic graph needs no dominator tree for either answer.

- SROA reuses a field definition when all predecessors already provide the same value. An unknown definition can be a back edge and requires a phi. Reserve the upper bound once. Until the second walk fills the inputs, the first operand holds the field index. This avoids a separate table for the sparse block prefix.
- Count skipped joins in the work estimate for inlining and compaction. Storage alone understates the cost of a branch-heavy caller. It can also skip compaction after promotion and leave unused stack slots in the final frame. The actual value count still bounds every array access.

- **`#run` needs the IR during the typecheck.** The checker asks the lowering for a procedure before the end of the typecheck. A procedure can be lowered only after its body and the bodies that it calls are checked. A cycle (a `#run` that calls the procedure that contains it) is a diagnostic of the checker, as today.
- **A polymorphic instance is a symbol with its own tree**, so it lowers on any worker as any procedure ([compiler_architecture.md](compiler_architecture.md), "The job system"). The interpreter can lower it on demand by the same rule.
- **Determinism.** The lowering of a procedure depends only on its symbol and the `Program`. A lowering on demand for `#run` and a lowering for the code give the same `Ir_Function`. A test compares the two.
- **The bootstrap chain.** `seed` from `bootstrap/seed/` compiles `src/bootstrap`, and `bootstrap` compiles `src/driver` in debug mode. After this change, that build goes through the IR. The fixed points `debug-1 == debug-2` and `release-1 == release-2` must hold at each step of the plan.
- **The speed of debug.** The AST backend wrote code in one walk. Lowering then selection is two walks. The debug floor stays 300,000 lines per second, with the goal of 1,000,000 ([speed_budget.md](speed_budget.md)). The measure decides before the AST backend is removed (step 3).

## Plan

Each step leaves a compiler that works and passes `./build/formulatool test`.

1. **Measure.** Done: `--no-fallback` ("The measure"), removed in step 4. The counts for `src/driver` and the tests are in this file.
2. **No fallback in release.** Close each cause of step 1, the largest first. Then the release build fails on a fallback. *Exit:* `ast_proc_count == 0` in release for the corpus, the compiler and each `tests/*.fm`. Done ("Step 2, the last refusals").
3. **Debug through the IR.** The debug mode lowers each procedure and runs no pass. *Exit:* `formulatool measure` shows the debug build of the corpus at or above the floor of [speed_budget.md](speed_budget.md), and the fixed points hold. Done ("Step 3, first round: debug through the IR").
4. **Remove the AST x64 backend** and the AST passes: `ast_*.fm`, `optimize.fm`, `sroa.fm`, `regalloc.fm`, and the AST parts of `float_opt.fm` and `simd_opt.fm`. *Exit:* no file of `src/codegen` reads an `Ast` node kind, except `asm.fm` for the body of an `#asm` procedure. Done ("Step 4: one code generator"), except the exit: the reachability walk, the static data of globals and the weight of a procedure for the schedule still read the AST in `src/codegen`, besides WASM.
5. **`#run` on the IR** ("Step 5: `#run` on the IR"). Write the IR interpreter, then remove `checker/comptime.fm`. *Exit:* the fuzzer (`formulatool fuzz`) and the `#run` tests pass, and `debug == release == #run` holds on the same IR. The memory of the IR interpreter is bytes, with addresses that survive a round trip through bytes, so the step removes the error `` `#run` cannot keep the address of `name` in bytes `` of the interpreter of the AST (`ct_address_check`, `tests/error_run_address_in_bytes.fm`, which then becomes a test that passes).
6. **WASM from the IR.** Write the stackifier and the WASM selector, then remove the AST WASM backend. *Exit:* the WASM tests pass, and no file of `src/codegen` reads an `Ast` node kind.

## Step 5: `#run` on the IR

The virtual addresses of frames and persistent data must fit the target pointer.
For 32-bit pointers, split the address space between the two regions. Otherwise
a pointer cast loses the high bit of the former data base at 4 GiB.

Status: **designed on 2026-12-11** (night of round 5, the owner asleep: each choice below is the recommended one, with its reason). Sub-step 1 is implemented (`ir/interpret.fm`, below).

### What it replaces

`checker/comptime.fm` and its parts in `const_eval.fm`, `decls.fm`, `workspace.fm` and `expr.fm`: a tree-walking interpreter of the typed AST, about 10,000 lines, with its own semantics of each construct (`Ct_Value` trees in a pool, a native frame for each call and each expression). It is the third reading of the language, after the x86-64 and WASM selectors of the IR. Its faults this round were all of the form "the interpreter does what the code does not": `transmute` between shapes, a union in bytes, an address in bytes (an error of its own), a slice in a constant, a deep value. Each was fixed in the interpreter, and each fix was a second copy of a rule that the lowering already has.

### The measure that sets the budget

On 2026-12-11, `check src/driver` (the frozen corpus of `cg.sh`) costs 2,305 million instructions, and `eval_comptime_run` holds 851 million of them inclusive: **37% of the check**. Nearly all of it is one constant, `WIDTH_TABLE :: #run width_table_make(string(#load("unicode_width.txt")))` of `std:term/style`, which the driver imports: a loop that parses 8 KB of text into a table. The CRC tables of `std:hash` cost little. So the budget is not "no slower": a loop of scalar code is where an interpreter of SSA values beats a walk of the AST, and the step must make `check src/driver` faster. Each sub-step measures `check` and `build` (`perf_cmp.sh`) and the share of the interpreter (callgrind).

### The memory: bytes with addresses of the target

- **One memory of bytes for each run of the interpreter**, in an arena of the host. A pointer of compile-time code is a 64-bit address of the target: `MEMORY_BASE` (64 KiB, so nil and small integers are no address) plus an offset in that arena. A load or a store checks the range against the used part of the arena, and a fault names the place in the source and the stack of procedures. So a string, a slice and a pointer are bytes like any value: a store into a buffer of `u8`, a `transmute`, a `mem_copy` of a record with a string keep the address. This removes `` `#run` cannot keep the address of `name` in bytes `` (`ct_address_check`): `tests/error_run_address_in_bytes.fm` becomes a test that passes, with the values that native code gives.
- **`transmute(uintptr)&x` gives the address of the target** that `x` has in the memory of the run: a deterministic number, never 0 for a variable. Today it gives the number of a cell (0 for the first local); the step does not patch that, it removes it.
- **The memory model is the target** (metaprogramming.md, "The interpreter"): the layout of the types of the target, little-endian, 64-bit addresses. A run for a 32-bit target is out of scope until such a target exists.
- **Constants and globals are mapped on first use.** A `Global_Address` of a constant whose data the run reads copies the bytes of that constant into the memory of the run, once, and keeps its address in a table of the run (symbol to address); a global of the program is the same, with its initial value. A write to a constant faults. Procedures have addresses in a range of their own (`PROCEDURE_BASE` plus the symbol number times 16), so a value of a procedure type is an address of the target too, and a call through it finds its symbol in O(1).
- **No address of the host reaches a value.** The arena of the host is only behind the translation; the order of the allocations is the order of the run, which is deterministic (one thread, the order of the source). So `--threads 1 == 16` holds for each value of `#run`, also for one that holds addresses.

### Calls as data

- **The frames are a list, not the native stack.** A frame holds its `Ir_Function`, the values of its SSA registers (8 bytes each; a vector value 16 or 32), its block and its position, and the place where its result goes. A call pushes a frame and the loop goes on; a return pops it. So the interpreter has no `CT_MAX_DEPTH`, no `CT_FRAME_*` and no step `interpreter_frames`: the depth of a recursion is bounded by the memory of the run and by the budget of instructions, which stays.
- **Resolve SSA inputs once before interpretation.** Reuse the optimizer’s operand walk, but keep the nops. Dropping instructions changes when a run reaches its step budget.
- **Each procedure is lowered once for the runs of a compile**, in debug mode (no pass), and kept in a cache of the program by symbol, in an arena that lives as long as the check. Lowering runs the same `lower_procedure` as a build, so `debug == #run` holds by construction for the semantics of each construct; release passes keep the semantics, which the fuzzer checks (`debug == release == #run`).
- **A value of SSA is 8 bytes; an aggregate lives in a slot.** The IR already gives each aggregate a `Slot` and moves it with loads, stores and copies, so the interpreter needs no aggregate value: a slot is a range of the frame's part of the memory of the run.

### The order of the check

- **A `#run` runs on the main thread** during the check, as today. A body that holds a `#run` leaves the parallel wave (compiler_architecture.md, "The parallel check of bodies").
- **A procedure that a run calls is checked, then lowered, at its first call** (today the interpreter checks it at once too). The lowering needs the types of the nodes of the body, so a body must be checked before it runs.
- **A cycle is an error that names it.** A `#run` in the body of `P` that calls `P` while `P` is checked cannot lower `P`: the error names the `#run` and `P` (`` `#run` calls `P`, whose check is not done ``). A constant whose `#run` reads the constant is the cycle of constants of today (`declaration_cycle_error`).
  - Done on 2026-12-11 for both interpreters: `Symbol_Info.body_checking` marks a body whose check runs, `check_single_proc_body` does not start it again, the interpreter of the AST reports the cycle at the call that meets it (`ct_fail_run_cycle`), and the interpreter of the IR gives the run to it. Until then the check recursed until the stack of the thread ended (`formulatool fuzz`, in a mutant: `return intrinsics.syscall(#run host_pid())` in `host_pid`; `tests/error_run_cycle.fm`).
- **Polymorphic procedures run their checked instance**, as today: the lowering of an instance is the lowering of its checked body.

### What the host gives

- **Intrinsics are IR ops** and need no host: the lowering already turns `mem_copy`, `unaligned_*`, `atomic_*`, `volatile_*` and the SIMD intrinsics into ops, which the interpreter runs as native code of the compiler where the op is a copy or a fill.
- **`base:compiler` is a table of host procedures.** Its procedures (`workspace_*`, `declaration_*`, `procedure_*`, `output_*`, `type_*`, `code_add`, `bytes_new`, ...) are declared in `base:compiler`; a call of one is a `Call` of its symbol in the IR, and the interpreter runs the host procedure of that symbol, which reads its arguments from the registers and the memory of the run and writes its results there. The procedures of `ct_eval_host_builtin` move into that table, with the same names and checks.
- **`#load` is a constant string**: its bytes are a constant object, which the run maps like any constant.
- **A foreign procedure and a raw `syscall` are an error** in pure `#run`, as today, with the help to build with `--impure`. Note: until 2026-12-11, metaprogramming.md described a native `--impure` mode (JIT, W^X, host bindings), and `ROADMAP.md`, "Maybe", said that it existed; `src/` has no code for it (no `mprotect`, no `IR_HOST`): `--impure` builds a build program as a program of the host and runs it. Both texts now say so.

### Results as constant data

- **A result is a constant object**: bytes, an alignment and relocations, each relocation a place in the bytes and a target, another constant object or a procedure symbol, with an addend. `Program.constant_objects` holds them; a constant symbol, a value of `#run` in a body, a note and a default name one by its index.
- **The commit walks the addresses, with a list.** From the bytes of the result, each 8-byte place that a type of the result marks as an address (a pointer, the data of a string or a slice, a procedure, a `cstring`, an `any`) and whose value is in the memory of the run is a relocation: its target is the allocation of the run that holds it (the arena of the run records the start and the size of each allocation), copied once into an object of its own, whose places the walk takes from a list. So a value of any depth commits with no recursion, and `CT_VALUE_NEST_LIMIT` and the three recursive walks of today (`dce_mark_value_procedures`, `write_ct_value_into`, `lower_ct_value_into`) go: the writer lays out an object with its relocations, reachability marks the procedures that its relocations name, and the lowering copies an object from its address, as `lower_run_value_data_into` does since 2026-12-11. A pointer into an object of a constant of the program is a relocation to that object; an address that is in no allocation is an error that names the value.
- **A scalar result is an immediate**, as today.
- **The checker reads a constant through its object**: a field of a constant of `#run` in another constant (`CHAIN.children[0].value`) is a load at the offset of the field, not a walk of a tree.

### Removed with the step

`checker/comptime.fm` and the `ct_*` parts of the other files of the checker; `Ct_Value`, `Program.ct_values` and the `CT_SYMBOL_BASE` symbols of nodes (a node with a value of `#run` names its constant object); `CT_MAX_DEPTH`, `CT_FRAME_*`, `CT_VALUE_NEST_LIMIT` and the step `interpreter_frames`; the error of an address in bytes; the entries of `ROADMAP.md` "An allocator for `#run`" (the allocator of the context in a run is an arena of its memory), "The expression of a nil pointer in `#run`" (a fault names its place in the source, from the place of the op) and "Complete names in the `#run` interpreter" (the interpreter of the IR is written with complete names).

### Sub-steps, each landed

1. **The core** (`ir/interpret.fm`): the memory with its translation, the frames as a list, the scalar and memory ops, branches, phis, calls and returns, the budget. Done on 2026-12-11:
   - A `#run` that is a call of a procedure with positional arguments runs on it first (`checker.run_on_ir`, which the driver installs: `checker` cannot import `ir`). It gives up on an operation that it does not run yet (vectors, the context, intrinsics, `Sqrt`, a global, a constant that holds an address), on a fault (a bound, a trap, a division by 0, a float that no integer holds) and past `CT_MAX_DEPTH` calls; the interpreter of the AST then runs the same call and gives its own diagnostic. The value of a module constant with no `#run` stays on the AST, which refuses its calls.
   - Its memory has two regions: the frames, which go back at each return, and the data of the run (strings, constants, arguments, the result), which lives to its end. A first form with one region freed the strings of a procedure that a callee had copied, and `strconv.parse_f64("nan")` read another string.
   - A result is converted to a value of the interpreter of the AST until sub-step 2: scalars, 128-bit integers, `bit_set` and `bit_field`, strings, records, arrays, slices (a slice of `u8` as its bytes, the `.Bytes` of the AST), unions (nil, or the variant and its value), procedures (their symbol) and nil pointers. An address of the run in a pointer gives up: the AST holds an address as a cell of its pool. The arguments take the same forms the other way. A procedure that returns a slice of its own slot (`return []string{"a"}`) gives up, as its frame goes back at the return; the AST gave that code, which points into a dead frame in the program, a value. A procedure that only the machine of the program can answer refuses in the lowering for `#run` (`Program.lowering_for_run`: `windows.available` of a weak import).
   - Before 2026-12-11, `lower_procedure` emitted phantom `Parameter` values for `is_param` locals of polymorphic instances created during a body's check; `lower_procedure` now skips `loc.is_param` entries at `i >= pt.field_count` (`tests/ir_no_phantom_parameters.fm`).
   - Measured on the frozen corpus: `check src/driver` -22.0%, a debug build -8.5%, a `--release` build -2.0% (`WIDTH_TABLE` and the tables of `std:encoding` and `std:hash` run on the IR). A comparison of the two interpreters on each `#run` that the IR finished, over all of `tests/`, found one difference, the region fault above.
   - **The forms that reach it** (second landing, 2026-12-11). Each `#run` that calls a procedure runs on the IR first:
     - A call takes named arguments and default values; a variadic parameter and a `#caller_location` stay with the AST.
     - An expression that the check typed (a `#run` in a body, the condition of an `#if` that the folder of constants does not fold) and that calls a procedure is lowered as a procedure with no parameter (`ir.lower_run_expression`), in an arena of the run that goes back at the next run. An expression with no call stays on the AST: it has no loop, and its lowering costs more than its walk; the 322 conditions of `#if` of the `#for` over fields of `std:command_line` in the driver cost +0.21% of a check on the IR. The test of "calls a procedure" walks the expression with a fixed stack (`ct_expression_calls`).
     - The value of a module constant and the condition of an `#assert` of the module reach the interpreter with no check, so nothing types them. The AST evaluates such an expression, and each call that it meets outside a procedure that it runs goes to the IR (`ct_eval_call_on_ir`), as does a nested `#run`. A call that the IR gave up on is not tried again (`Ct_Eval.ir_gave_up_node`). Within a procedure that the AST runs, a call stays there: it can take the address of a local.
     - Refused: a check of such an expression before its run, with its errors suppressed, as `#if` guesses do. It ran the `#run` and the bodies that the expression reaches as a guess, under the rules of a guess (`const_eval.fm`: an error of a constant under suppression leaves it unevaluated), and `#assert(#run check_text_in_body() == 0)` of `tests/string_value_parameters.fm` failed; the errors of those bodies also came twice. The check of each `#run` before it runs, with its own errors, is sub-step 3. An expression that no check typed never lowers: `#location(target)` as a module constant lowered with no symbol and gave line 1.
     - A callee whose body has an error stops each form with the errors of the body only (`ct_fail_body_reported`, `tests/error_run_body_error_forms.fm`).
     - Measured: `check src/driver` +0.03% (the walk of the 255 typed conditions), a debug build -0.01%. The comparison of the two interpreters at the three entries over `tests/` (1,104 runs at the root, 136 calls, 32 nested `#run`) found no difference of value.
   - **Operations and globals** (third landing, 2026-12-11):
     - The scalar operations that the lowering makes from builtins: `Sqrt`, `Float_Min` and `Float_Max` (the second operand on equal values and NaN, as `minsd`), `Byte_Swap`, the three counts of bits on the bits of the type only, `Mul_High`, `Add_Carry`, and `Rotate`. `Fma` stays out: only the optimizer makes it, and the host has no fused operation.
     - The instructions that one thread answers as the code does: a fence and `pause` do nothing, an atomic operation is its load and its store, `rep movsb` moves one byte after the other upward. A system call, the cycle counter, `cpuid`, a random number and the instructions of a kernel stay with the AST, which gives its error or its value.
     - Constants and globals have one address for each run (`interpret_symbol_address`, the table of the run of the design), so each procedure reads and writes the same bytes. A global takes its initial value at its first use, which the AST evaluates on a copy of the evaluation, as `ct_get_or_init_global` does. The initial value of an `@(static)` local is the third child of its declaration, as `lower_startup` reads it (`interpret_initial_value`): the first form read the second, so such a local started at zero, with no error (`STATIC_COUNT` of `tests/run_globals.fm` was 1, fixed in the next landing). A run owns the globals only when it is the whole evaluation (`Ct_Eval.ir_whole_run`: the root of a `#run`, after arguments that read no global): a run within an evaluation of the AST gives up on a global, as the two would not see the writes of each other (`#assert(bump(1) + bump(1) == 83)` of `tests/run_globals.fm`). A run does not start within a run: the initial value of a global can call a procedure.
     - Fault found on the way: the bytes of a record or an array argument came from `Program.ct_values`, not from the pool of the evaluation that made the value, so such a run gave up, and would have read another value when the kinds matched. `interpret_write_value` takes the values that the elements index.
     - Tests: `tests/run_scalar_operations.fm`, `tests/run_globals.fm`, the record arguments of `tests/run_expression_on_ir.fm`. The comparison of the two interpreters over `tests/` (1,138 runs at the root, 180 calls) found no difference of value.
   - **Vectors** (2026-12-11). A value of a vector type has a place of its size in the frame, and its register holds the address of the place: a vector is bytes, as in memory. `Vector_Load` and `Vector_Store` copy them; `interpret_prepare` turns a `Load` and a `Store` of a vector into these, which have the same address, so the scalar forms in the loop test no kind. A `Phi` copies the bytes of its value, all read before one is written (`interpret_go_vectors`); a parameter copies the place of the caller, and a return copies into the place of the result in the caller, or into the data of the run for the result of the run. `Vector_Value` runs each lane with the scalar operation of its kind, `Vector_Mask` reads 16 bytes as the selector does. The operations on vectors are in `interpret_vector_step`, out of the loop: with them in the loop, its register allocation cost 1% of `check src/driver`. A literal constant with no `#run` (`SPREAD :: Bytes{...}`) has no value of the AST, as the writer writes it from its nodes: the AST evaluates it at its first use in a run. A constant of each type is written at its first use, strings and records with strings too (`tests/run_constant_strings.fm`); the write gives up on a value that holds an address of the AST. A procedure value as an argument of a run is its address. Test: `tests/run_vectors.fm`, the procedures of `tests/simd_ir_lanes.fm` with their values. Cost: `check src/driver` +0.08%, from the test of a flag at a return, a select, a negation and the entry of a call.
2. **Results as constant objects**: aggregates, strings, slices, unions, pointers into constants, procedure values; the writer, reachability and the lowering read objects. Exit: each result of a run on the IR is an object; `tests/error_run_address_in_bytes.fm` passes as a test of values.
3. **The host**: `base:compiler`, `#load`, notes, the order of the check and its cycles, and the check of each `#run` before it runs. Exit: the build programs (`tools/formulatool/build.fm`) and the notes run on the IR.
   - **`base:compiler` host builtins run on the IR** (2026-12-11): when `Program.lowering_for_run` is true, `lower_host_builtin` lowers each `base:compiler` call to `Intrinsic(.Host_Builtin)` (while native code keeps its trap), and `interpret_host_builtin` reads arguments into `Ct_Value`s, calls `checker.eval_host_builtin_values` (shared with `ct_eval_host_builtin`), and writes the result (including `.Typeid` and `.Tuple` values for `Source_Span` and note lookups) back into registers or run memory. `tools/formulatool/build.fm --release` runs on the IR, producing a byte-for-byte identical `formulatool` binary with **−8.62% fewer instructions** (12.15 B → 11.10 B, `--threads 1`); `check src/driver` +0.007%.
   - **The operand of a `#run` is checked before it runs** (2026-12-11), in three places whose scope is known: the value of a module constant (`X :: #run f(...)`, the module), the condition of an `#assert` of the module that the folder of constants does not fold (the module), and a `#run` in a body (the checker of the body). `check_run_operand` checks the expression as code, with its errors shown; an error of the check stops the run, with no error of the interpreter. Before, no check typed these operands: the interpreter of the AST evaluated them with no types, and the interpreter of the IR, which lowers typed code only, gave the module constants and `#assert` to it (331 runs of `tests/`, now 269).
   - A first trial found that such a `#run` can run before the pass that types the procedures: `SIZE :: #run cells_size()` of `tests/nested_instances.fm` runs while the type `Cells(SIZE)` of a field is resolved, and the check found no signature for `cells_size`. The check of a call now resolves the signature of a procedure at its call when its pass has not come yet, as the interpreter of the AST does (`ct_call_proc`).
   - A `#run` inside a constant expression that `const_eval` folds (`#assert(#run f() == 3)` folds the `#run` itself, `eval_const_int`) is checked when no body is in its check (`Program.active_bc` is nil): its declaration is then one of the module. `const_eval` serves the constants of a body too, where a `#run` reads a local constant through `Program.local_consts`, which the scope of the module lacks: there it stays unchecked, with the other callers of `eval_comptime_run` that have no checker of a body (269 untyped runs of `tests/`, now 30).
   - A procedure that a run calls has an error in its body: the run now fails (`Interpreter.failed`), where it gave up and the interpreter of the AST checked the body again, which reported the error twice (`tests/error_run_body_error_forms.fm`, found by the check of `#assert`).
4. **The allocator of the context in a run**: an arena of the memory of the run. Exit: `tests/` and the modules of modus have no `#run` that the AST interpreter runs. The context and its allocator are done on 2026-12-11:
   - The interpreter keeps the register of the context for the run (`Interpreter.context`, the `r15` of the code): `Context_Set` writes it and `Context_Address` reads it. It starts at the default record of the run, which `Context_Default_Address` gives: made at its first use in the data of the run, with the allocator of the run in `allocator` and `temp_allocator`, and each other `#context_default` as the AST evaluates it.
   - The allocator of the run is a procedure of the host at `INTERPRET_RUN_ALLOCATOR`, below the addresses of the procedures of the program. It answers `Allocator_Proc` of `std:memory`, whose modes and errors it reads by name: an allocation and a resize take new bytes of the data of the run, zeroed, and a resize copies the old bytes; a free and a free of all do nothing, and the bytes go at the end of the run; `Query_Features` gives the modes that it answers, and `Query_Info` is `Mode_Not_Implemented`. A program with no `std:memory` has no call of an `Allocator_Proc`: the allocator then gives up.
   - Refused: the arena of `std:memory` as the allocator of the run. Its record would live in the memory of the program, which a fault of the program can overwrite, and the interpreter would need the symbols of a library to make it.
   - The AST gives `#run` the defaults of the program: the heap of `std:os`, a system call, or no allocator. So a `#run` that allocates through the context runs on the IR only, as an address in bytes does, until sub-step 5 removes the AST.
5. **Removal**: `comptime.fm` and each part listed above; the dispatch and `--run-paths` go.
   - **The census of the interpreter of the AST** (2026-12-11, over `tests/`, each root evaluation of `eval_comptime_run`): 7,876 evaluations. 1,534 calls ran on the IR. The AST took 6,079 values of constants (162 distinct sites, mostly local constants such as `header_size :: size_of(T)` and `f64` literals of std:math), 163 expressions with no call (15 sites), 59 calls that the IR gave up on (39 sites, mostly `base:compiler` and slice or union values; 16 of them faults), and 29 untyped expressions (17 sites). Measured the same day on the frozen corpus, the interpreter of the AST is 0.11% of `check src/driver` and the interpreter of the IR 8.7% (`interpret_loop`, `WIDTH_TABLE`): the removal gives one semantics and less code, not a faster check.
   - **The values of constants fold first** (2026-12-11): `constant_value_fold` folds the value of a constant with no `#run` as a constant of the module is folded, with its type (`infer_const_explicit_type`, `!` of an untyped boolean as `bool`, an integer at the width of its type): an integer, an enumeration or a boolean of at most 64 bits, or a float. Compared with the AST on each of the 6,079 values of `tests/` before the change: 5,536 equal, 556 left to the AST (sets, aggregates, strings, 128-bit integers), and 3 that differ, the length of a constant string, which the AST typed `int` in a body and the module types as an untyped integer: the fold takes the rule of the module (`tests/local_constant_fold.fm`). An error of the fold stops the evaluation, so the AST does not report it again. Cost: 0. A second landing the same day folds sets of at most 8 bytes and strings: 6,026 values equal to the AST, 66 left to it (arrays, records, unions and 128-bit integers of `std:binary/elf` and of the tests), and the same 3 that differ. A third landing folds typed 128-bit integers (with 128-bit unary/binary operations and conversions in `eval_const_typed`), 16-byte `bit_set` constants, and enum dot-shorthand constants; on the IR interpreter, `interpret_run` now passes 128-bit arguments by address and supports nested `#run` evaluations (swapping `frames` and journaling touched `symbol_addresses` so on-demand `#run` constants like `CRC32_IEEE_TABLE` run on the IR without disturbing `interpret_loop`; `tests/run_nested_and_wide.fm`). A fourth landing extends `constant_value_fold` with `constant_aggregate_fold` (arrays including `T.[...]`, structs with field defaults, slices, `#simd`, unions, `nil`, and field/index reads of constant aggregates) and enables IR `#run` during `waiting_mode` (with the `wave_closed` guard in `interpret_procedure`), eliminating all `std:binary/elf` and `std:hash` AST fallbacks and leaving only 9 non-error `constant_value` sites across all 651 test files (check cost -0.239%). A fifth landing keeps the top frame's stack memory alive until `interpret_read_value` completes (with `CT_VALUE_NEST_LIMIT` enforcement), supports nil-pointer-optimized (`tag_size == 0`) unions, unbounded call argument counts (fixing `pe.headers_write_full`), and `Intrinsic_Kind.Divide_Wide` (`x86_div`) in `src/ir/interpret.fm`, plus `#location`, procedure literals, `Maybe` conversions, AST-backed aggregate constants, `bit_field` enum fields, committed array indexing, `enum_valid`, and `#bake_arguments` constant folding in `src/checker/`, plus reporting `#run` recursion cycles, foreign/`#asm` calls, host-reading intrinsics, constant variable reads/calls/cycles, and checking `#run` operands in polymorphic return types with the right `Body_Checker` file — reducing `eval_comptime_run` AST-interpreter fallbacks across all 652 test files to **zero (0)** (also fixing a latent `len(SLICE_CONST)` bug in `eval_const_int` that folded constant slice lengths to `0`). The final landing of step 5 migrates `#modify` (`lower_modify_block` + `interpret_run_modify`), `#abi`, `#insert`, `@(note)`, `#context_default`/global initializers, and `src/bootstrap/main.fm` onto the IR interpreter and `constant_value_fold`, removes `std:format` and 19-digit float literals from `src/ir/interpret.fm` so `seed` builds `bootstrap` in 0.55 s, deletes the ~9,200-line AST interpreter from `src/checker/comptime.fm` and `ct_eval_host_builtin` from `src/checker/workspace.fm`, shrinks `Ct_Eval` from ~50 KiB to ~128 bytes, raises `CT_MAX_DEPTH` to 1024 heap frames with zero native stack growth (`tests/deep_run.fm`), and trims `debug-1` by 667 KiB (−9.7%) and `stage3_release` by 679 KiB (−8.6%) with fixed points verified.
   - **Faults of a `#run` on the IR** (decided by the owner on 2026-12-11, Option A, implemented): when `context.assertion_failed` is set, a failed `assert`, `panic`, `Bounds`, or reported `Trap` invokes that handler on the IR interpreter with the same message and `Source_Place` as native code. When the fault stops the `#run` (no handler, `"contextless"`, division by zero, nil pointer, or a fault inside the handler), the error points at the exact failing operation with its subject-named message (`` the index `7` is outside a length of `3` ``, `` the slice bound `9` is outside a length of `3` ``, `division by zero`, `assertion failed during #run`, `` a pointer of the type `^Node` is nil ``) plus a `note: reached from #run at ...`. `lower_trap_report`, `BUILTIN_ASSERT`, `BUILTIN_PANIC`, `BUILTIN_TRAP`, and pointer dereferences (`lower_run_nil_check`) attach these places and messages when `Program.lowering_for_run` is true (zero change to native code). `tests/error_assert_handler.fm` and `tests/error_bounds_handler.fm` now pass with no known-fault annotations. Exit: `debug == release == #run` on the same IR in the fuzzer, the `#run` tests, and `check src/driver` at or below its cost of 2026-12-11.

### Refused

- **Keep the AST interpreter for the constants of the checker and run the IR for the rest.** Two semantics stay, and the constants are where the faults of this round were.
- **A value of the interpreter as a tree of cells** (the `Ct_Value` of today). An address cannot go through bytes, and each walk of a tree recurses on the native stack: the two faults that this step removes.
- **Native code for pure `#run`.** It would be faster, but W^X and a second backend in the check are a cost that waits for a measure: the entry "Native execution of pure compile-time code" of `ROADMAP.md`, "Maybe", keeps its condition (a share of the interpreter above 10% of a build of modus).
## The test that breaks this design

Since step 4 the compiler is the first check: it has no path other than lowering, then passes, then selection, and a refusal is an internal error, so `formulatool test` fails when any procedure of any test, of the corpus or of the compiler takes no IR path. A second check fails if a file outside `src/checker` and `src/ir/lower*.fm` reads an `Ast` node kind; it waits for steps 5 and 6 and for the walks of `src/codegen` that step 4 left ("Step 4: one code generator").

## Refused forms

- **Keep the AST backend for debug speed.** It is the second backend that [compiler_architecture.md](compiler_architecture.md) refuses: two readings of the semantics drift apart. If step 3 misses the debug floor, the answer is a faster lowering or a faster selection, measured. The other answer, a one-pass debug backend in the form of TPDE, is in `ROADMAP.md`, "Maybe", with its own condition.
- **A fallback with a warning.** A warning does not stop a divergence. A path that compiles nothing is removed.
- **A high IR beside the SSA IR** (a structured IR for WASM, an AST IR for the interpreter). Each IR is a translation and a set of passes to keep ([compiler_architecture.md](compiler_architecture.md), "Refused forms").
- **`#run` on the AST to start faster.** A run must execute the code that the program executes. A second interpreter is a second semantics.

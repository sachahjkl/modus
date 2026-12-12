# Constructs over intrinsics

Status: **All planned constructs implemented (2026-12-07).** Implemented: `^volatile T` and `[^]volatile T`, `Atomic(T)` prelude polymorphic record (default `.Seq_Cst`, `.load`/`.store`/`.add`/`.sub`/`.and`/`.or`/`.xor`/`.nand`/`.exchange`/`.compare_exchange`, and atomic `=`/`+=`/`-=`/`&=`/`|=`/`~=`), saturating (`+|`, `-|`, `*|`) and checked (`+?`, `-?`, `*?`) integer operators, `bit_set` `.first` and `.last`, `#secure x = {}`, big-endian prelude types (`u16be`..`i64be`) with bounds-checked `read(bytes, T)`/`write(bytes, value)`, `#simd[N]T` and `#simd[auto]T` comparisons (`#simd[N]bool`), `select`, `reduce`, horizontal `min`/`max`, `bits(mask)`, vector saturating operators, `for #simd` contract checking (`#reduce`, `#no_vectorize`) including `#soa` vector loops, and zero-allocation element-wise numeric slice operations (`dst = a + b`, `dst += b`, `dst *= s`). The decisions:

1. The contract loop is `for #simd`: the promise is on one loop, at its place, not on a whole procedure.
2. `Atomic(T)` is a polymorphic record of the prelude. The compiler knows the type only to lower its accesses; the type system gets no special case.
3. The default order of `Atomic(T)` is sequential, as `atomic_load` of Odin. Measured in modus on 2026-12-01: 1,155 atomic calls with no order, 306 with an order (114 `.Relaxed`, 109 `.Acquire`, 55 `.Release`, 7 `.Seq_Cst`, 2 `.Acq_Rel`). An access that needs another order names it.
4. Saturating and checked arithmetic are the operators `+|`, `-|`, `*|` and `+?`, `-?`, `*?`. No other operator is added.
5. `#simd[auto]` comes after the build has target features: with SSE2 only, it is always 16 bytes.
6. The translator does not rewrite modus to the constructs. After the switch of modus to formula, a rewrite tool converts `volatile_load`/`volatile_store` to `^volatile T` and the atomic intrinsics to `Atomic(T)`, file by file; the other intrinsics of modus stay.

This file proposes types and operators that carry the meaning that user code expresses today with calls of `base:intrinsics`. The intrinsics stay. A construct lowers to the same IR as the intrinsic that it replaces. Section "Open questions" lists the decisions that the owner must take first.

## The principle

- **An intrinsic fits a local, rare use**: `cpuid`, `pause`, a port of the processor.
- **A use that repeats needs a type or an operator.** The fault of a repeated use is to forget the intrinsic once: a plain read of an atomic, a plain write to a device register, a load of a word of the wrong byte order. A type makes the fault impossible; an intrinsic does not.
- **No hidden cost.** No construct allocates, calls a hidden procedure, or depends on run-time type information.
- **No hidden fallback.** A construct that cannot lower as it promises is an error with its place, not a slower program.

## Full control stays

Each construct is a layer over the intrinsics, never a wall:

- **The intrinsics stay in `base:intrinsics`.** A program may mix both forms in one procedure.
- **Each choice of a construct has an explicit form**: the width of a vector (`#simd[8]f32` rather than `#simd[auto]f32`), the memory order of an atomic, the place of a volatile access.
- **The lowering is visible**: `formula ir <file> <procedure>` shows the IR, and the IR is the same as the one of the intrinsic form.
- **A contract that fails is an error**, so an advanced user never has to read the machine code to learn that a loop did not vectorise.
- **Opt-outs exist**: `#no_vectorize` on a loop, a plain pointer cast instead of a typed read.

## SIMD

1. **The vector type carries the operations.** `#simd[N]T` already takes `+`, `&`, `==` and broadcast constants. Add: a comparison gives `#simd[N]bool`; `select(mask, a, b)`; `reduce(+, v)`, `min(v)`, `max(v)`; `bits(mask)` gives a `bit_set[0..<N]` (today `simd_extract_msbs`).
2. **A loop with a contract: `for #simd i in 0..<n { ... }`.** The body is scalar. The checker refuses what prevents lanes: a dependence between iterations, an opaque call, a branch that is not a `select`. A reduction is declared: `#reduce(+) total`. The lowering makes lanes and a scalar tail.
3. **Element-wise operations on arrays and slices**: `c = a + b` on `[]f32`, lowered by the loop of item 2.
4. **`#soa` with item 2**: `for #simd &p in particles { p.x += p.vx * dt }` loads each field as a vector.
5. **The width of the target**: `#simd[auto]T` takes the widest vector of the target features of the build (`base:target`). A choice at run time stays explicit, with `@(target_feature)` and a selection at load.
6. **`#run`** runs the scalar form, so compile-time execution stays deterministic.

## Memory and devices

- **`^volatile T`**: each access through the pointer is volatile. It replaces `volatile_load` and `volatile_store` (369 uses in modus).
- **`Atomic(T)`**: each read, write and `op=` is atomic, with sequential order by default. `x.load(.Acquire)` and `x.store(v, .Release)` give the order. A plain access does not exist. It replaces most of the 15 kinds of atomic intrinsics (`atomic_load` alone: 603 uses).
- **Typed reads from bytes**: `read(bytes[i:], u64le)` and `write(bytes[i:], value)`, unaligned and bounds-checked, with the order of the type. It replaces `unaligned_load((^u64le)(&b[i]))`.
- **`#secure x = {}`**: a store of zero that no pass removes. It replaces `mem_zero_volatile`.

## Arithmetic and bits

- **`a +| b`, `a -| b`, `a *| b`**: saturating, on integers and vectors.
- **`a +? b`, `a -? b`, `a *? b`**: give `(value, ok)`, so `x := a +? b or_return` works.
- **`set.first`, `set.last`** on a `bit_set`: the least and the greatest element (tzcnt, lzcnt). `count_ones` and the other bit intrinsics stay for plain integers.
- **Products of 128 bits** need nothing: the optimiser recognises `u64(u128(a) * u128(b) >> 64)` as one `mul`.

## What stays an intrinsic

- `cpu_relax`, prefetches, `x86_cpuid`, `x86_xgetbv`, `x86_rdrand`, `x86_rdseed`.
- The privileged instructions of the kernel (ports, MSRs, control and debug registers), until a declared `asm` exists.

## Refused forms

- **Implicit auto-vectorisation**: its performance is invisible and changes with an unrelated edit.
- **Generic iterators with closures**: they need hidden calls or allocation.
- **Removing the intrinsics**: a library and the kernel need the lowest level.

## Effect on the translator

None is required: the translated code of modus keeps its intrinsics. A later pass of the translator can rewrite the patterns that it recognises (`volatile_load(p)` on a pointer that is only read so) to the constructs, file by file.

## Order of the work

1. The operations of the vector type, and `^volatile T`.
2. `for #simd` with its contract.
3. `Atomic(T)`, the typed reads, the saturating and checked operators, `first` and `last`.
4. Element-wise operations on slices, `#soa` loops, `#simd[auto]`.

# The context in the IR

Status: **Implemented on 2026-12-09, for debug and release.**

## Purpose

`push_context` and `context = value` change the context for a block ([../features/context.md](../features/context.md)): each call inside the block sees the new record, and each exit of the block gives the old one back. The lowering writes this once, with two operations, and no pass can move a read of the context across a change of it.

## Design

- **`Context_Address`** is the value of `r15`: the address of the current context. It has no operand.
- **`Context_Set`** sets `r15` to its operand. It has an effect, so each pass keeps it in place and in order with the calls around it. The selection emits one `mov r15, operand`.
- **`Context_Default_Address`** is the address of the default record in data, which the entry fills from `#context_default`. `push_context() { ... }` and `context_default()` copy it.
- **`Ir_Function.sets_context`** is true when the function has a `Context_Set`. Then `ir_has_effect` reports each `Context_Address` as an effect: GVN does not merge two of them, LICM does not hoist one, the if-conversion does not speculate one, and each reads `r15` at its own place. In a function without a set, `r15` does not change, so `Context_Address` stays pure and the passes move it freely.

### The lowering of a push

1. A `Slot` of the size and the alignment of `Context`. The old value of `r15` is an SSA value, not a part of the slot.
2. `old := Context_Address`, before the new record is written: the value of a field can read the context, and it reads the old one.
3. The record: the whole value (`push_context c`, `context = c`), a copy of the current context then the named fields (`push_context(allocator = a)`), or a copy of the default (`push_context()`).
4. `Context_Set(slot)`, then a restore entry on the stack of defers, with `old`, at the depth of the block of the push. For `context = value`, the depth is the depth of the enclosing block, so the restore runs at its end ([../features/context.md](../features/context.md), "An assignment to the context").
5. Each exit emits the defers down to its own depth (the end of the block, `return`, `break`, `continue`, `or_return`, the return of an `#expand`). The defers of the block run first, with the new context; then `Context_Set(old)`; then the defers outside the block, with the old context.

The lowering sets `uses_context`, so the allocator keeps `r15` out of its pool. A `"contextless"` or `"c"` procedure has no context at entry: `old` is then the callee-saved value of its caller, and the restore gives it back, as the convention requires.

### The slot of the record

The address of the slot goes to `Context_Set`, which no analysis knows as a memory access, so the slot escapes:

- **The alias analysis** treats it as memory that a call can read. The stores of the fields stay before the calls of the block.
- **SROA** does not split it.
- **The sharing of frame slots** ([ir_stack_slots.md](ir_stack_slots.md)) keeps it live from its first access to the end of the procedure: the lowering emits no `Slot_End` for it, so no other slot takes its place while `r15` points to it.

## Subtleties

- **The inliner does not inline a procedure with a push** (`has_push_context`, `opt_inline_calls`). A callee that only reads the context and that is inlined into a function with a push keeps its `Context_Address` at the place of the call, since the caller has `sets_context`.
- **A bounds check and a reported trap read `r15` when they fail**: the handler is the one of the context at their place. `Bounds` has an effect and `Trap` ends its block, so each stays in order with `Context_Set`. A check where no context is in force (`FLAG_CHECK_DEFAULT_CONTEXT`) sets `r15` to the record of the defaults in its cold block, which never returns, so the procedure keeps `r15` for its values outside it ([../features/context.md](../features/context.md), "A check with no context").
- **The inliner carries `uses_context` and `debug_checks_use_context` of the callee to the caller** (`opt_inline_calls`). The allocator keeps `r15` for a procedure with a call or with these flags. A caller whose last call was inlined has no call left, so without the flags it gave `r15` to a value, and an inlined check that failed read that value as the context: a crash with no report in release (`tests/inline_bounds_context.fm`, before 2026-12-09). Cost: 128 bytes of the 5,608,471 of the code of `src/driver` in release.
- **A trap leaves `r15` changed.** It does not return, so no caller sees it.

## Refused forms

- **The context as a variable of the lowering**, with each read taking the current SSA value and each call taking it as a hidden operand. A call reads `r15` in the machine, so the call form would change for every procedure; and an inlined callee brings its own `Context_Address`, which still needs an order.
- **`Context_Address` always with an effect.** The procedures that only read the context (an allocator in a loop) would lose GVN and LICM on it, for a case that only the procedures with a push have.
- **The old `r15` in the frame**, as the AST backend did. An SSA value lets the allocator choose a register or a frame place, and the lowering needs no second slot.

# Shared stack slots in the IR

Status: **Implemented on 2026-12-09 for slots of 64 bytes or more, and on 2026-12-10 for slots of every size, in debug and release.**

## Purpose

Two slots that are never live at the same time take one place in the frame, whatever their size. A procedure that fills six 64 KiB buffers one after the other then has a frame of 64 KiB, not 384 KiB. A dispatcher with a `switch` of many arms has a frame of its largest arm, not of the sum of the locals and temporaries of each arm: `ct_eval_intrinsic` went from 7,152 to 928 bytes, `lower_expr_scalar` from 3,200 to 288. This matters for deep recursion, for the small stacks of fibers, for the stack probes of large frames, and for the depth of `#run` (`CT_FRAME_*` in `src/checker/comptime.fm`).

The AST backend, deleted in step 4 of [one_ir.md](one_ir.md), did this with `color_proc_stack_slots`, which read the AST. The IR path gave each slot its own place, in both modes; `tests/dce_stack_rodata.fm` found it when debug started to go through the IR.

## Design

Three parts, each where its information is:

- **The lowering marks the end of each scope.** At the end of a block that falls through, after its defers, `lower_stmt` emits one `Slot_End` for each local that the block declared and that lives in a `Slot` of its own. Only the lowering knows the scopes, and the rule of the language: a pointer to a local is valid until the end of the scope of the local.
- **The register allocator records the events** (`slot_analysis_begin` and `slot_note_instruction`, `src/backend/stack_slots.fm`). Before its walk that extends the intervals of the values, one walk over the values gives the origin of each value: the slot whose address it holds, or none. That walk already counted the slots before. In its walk over the instructions, the allocator reads the operands of each instruction; when one of them has a slot as origin, it gives the instruction to the analysis.
- **The allocator places the slots** (`stack_slots_place`), after the linear scan, on the positions of its own linear order. It computes an interval for each slot that an instruction reads or writes, then gives two slots one place when their intervals do not meet. A slot that no instruction reads or writes gets no place. With fewer than two slots in the frame, nothing can share: each slot takes a place of its own and the analysis records nothing.

### The interval of a slot

The analysis follows each address that comes from a slot through `Add` and `Subtract` of an offset. An address that goes anywhere else than the address operand of a `Load`, `Store`, `Vector_Load`, `Vector_Store`, `Zero`, `Copy`, `Move_Memory` or `Fill_Zero`, or the result buffer of a `Call`, makes the slot **escape**: a call, a store of the address, a `Phi`, a `Select`, a comparison, a return.

- **A slot that does not escape** has each of its reads and writes in the IR. A backward liveness gives where its bytes are live. A `Zero` or a `Copy` of the whole slot, the result of a call into the whole slot, and a `Slot_End` end the liveness (above them, the bytes are dead); any other access needs them. The liveness carries the bytes around a loop that reads them before it writes them.
- **A call writes its result type, not its buffer.** The lowering gives a call the base of a larger slot as its buffer: a variant into a union (`u: Choice = make_big()`), the first field of a literal (`Pair{first = make_big()}`). Such a call writes a part of the slot, so the bytes after its result stay live above it. The selector gives the size of the result of each call (`Register_Convention.call_result_bytes`, from the type of the callee). Until 2026-12-09 a call into the base of a slot ended the liveness of the whole slot; no test showed it, as in each such form today a `Zero` of the whole slot comes first or the other bytes are never read, but a lowering that writes `x.first = make_big()` straight into `x` would have let another slot take the bytes of `x.second`.
- **A call that also takes the slot as an argument** reads the slot through that argument, so the slot escapes. No source gives that form today: an assignment writes the result of a call into a temporary first, and a named result is a slot of its own. So no run test reaches the rule ([tests_as_code.md](tests_as_code.md), "Rules that wait for patterns").
- **A slot that escapes** can be read through its address anywhere in its scope. A forward reachability from each access to the next `Slot_End` gives where it can be read: an exit from the scope by `return`, `break` or `continue` carries no `Slot_End`, so the slot stays live on that path to the end of the procedure, or around the loop. Without a `Slot_End` (a temporary, or a local of the body of the procedure), the slot lives from its first access to each block that the access reaches.

The interval is the least and the greatest position of the live parts, as for the interval of a value. Each block where the slot is live at entry adds its start, each block where it is live at exit adds its end, and each access adds its position (a `Slot_End` adds its position only for a slot that escapes).

### A cost that grows with the code

Each part costs in proportion to the instructions, the blocks or the slots, never to their products:

- **The events.** For each slot and each block with an event of the slot, one record keeps whether the first event reads the bytes and whether the last event is a `Slot_End`. The records of a slot form a list. The allocator gives the instructions in the linear order, so the events of one slot in one block follow each other.
- **No slot, no origin analysis.** The allocator checks the full opcode array, including values outside the reachable block order. If no `Slot` exists, no value has a slot origin.
- **The liveness.** Each slot walks the blocks where it lives, from the records that start it: backward from a block whose first event reads the bytes, forward from a block whose last event is an access. A block with an event of the slot stops the walk. The blocks carry the number of the slot as a mark, so no array is cleared between two slots, and the walk keeps its pending blocks in an explicit stack.
- **The reach of an escaping slot without `Slot_End`.** It is each block that its accesses reach, with no block that stops it. One pass in the reverse of the order gives, for each block, the least start and the greatest end of the blocks that its successors reach (`slot_reach_compute`); the passes repeat only for the edges back to the head of a loop. Each such slot then reads one entry for each of its records. These slots are most of the slots that escape: on 2026-12-10, 334 of the 14,509 slots that escape in a debug build of `src/driver` had a `Slot_End`, and the others made 97% of the forward walk.
- **The placement.** The slots go in the order of the starts of their intervals, ties in the order of the values. A sweep frees the place of each slot whose interval ends before the start of the next one, in the order of the ends of the intervals. Each free place is in a list of its size class (one class for each 8 bytes up to 512, then four for each power of two), and a mask of the classes finds a free place without a scan of the places. A sort of up to 32 keys is an insertion sort, as the keys come almost in order; above, it is `radix_sort_u64` of `std:sort`.

Measured on a build of `src/driver` with one thread (`perf stat -e instructions:u`), against master d8d624a: debug 4,906,334,268 instructions against 4,915,799,715 (−0.19%), release 23,530,606,619 against 23,636,617,066 (−0.45%), `check` 1,793,503,614 against 1,792,046,449 (+0.08%). The analysis for slots of every size costs less than the analysis of master for slots of 64 bytes or more, which kept a bit set for each block and each slot.

### The placement of a slot

- **A slot takes a free place of its size class first**, else the least larger class when that place has at most twice its size, else the greatest smaller class: that place grows to the size of the slot. Else the slot takes a new place.
- **A small slot never takes a much larger place.** A 16-byte slot in a free 64 KiB place keeps it while it lives, so a 64 KiB slot that starts then takes a new place. Without that rule, `command_build_or_check` grew from 186,496 to 273,984 bytes.
- **The places take their offsets after the sweep**, in the order in which the sweep made them. A place holds one slot at a time, so its size and its alignment are the greatest of the slots that it held.
- **The layout is a function of the IR.** The sort key of a slot is its position and its number in the order of the values, the sweep takes the free places from lists in a fixed order, and no step reads an address or the thread count. So the layout is the same for each thread count.

## Subtleties

- **A local with no zeroing** (`buf: [N]u8 = ---`) has no access that ends its liveness: its slot is live from the entry of the procedure to its last use. That is correct and gives less sharing.
- **The passes keep `Slot_End`.** It has an effect (`IR_OP_HAS_EFFECT`), so no pass moves it. SROA, the alias analysis, the vectoriser and SLP skip it when they count the uses of a slot, so a marker never makes a slot escape. The inliner copies it with the slots of the callee. The selection emits no code for it.
- **A marker changes no decision of the passes.** SROA removes the `Slot_End` of each slot that it promotes, as that slot has no bytes left. The inliner does not count a `Slot_End` in the size of a callee. Without these two rules, a callee with small locals counted more instructions, and the release inliner refused callees that it inlined before.
- **The two kinds of slot need two analyses.** The liveness of a slot that escapes cannot come from its accesses, as the reads through its address are not in the IR. The scope of a slot that does not escape is too long: six buffers in one block, each read only before the next is declared, share one place only by their liveness (`six_same_block_direct` and `six_small_same_block_direct` in `tests/dce_stack_rodata/lib.fm`).
- **A value can come before its operand** after a pass. The walk over the values then marks it, and `slot_origins_resolve` follows the chain of its operands with an explicit stack, so the length of a chain is bounded by memory, not by the stack of a thread.
- **An unreachable block is out of the order** of the allocator: its `bend` is 0, and the walks skip it, as the liveness over the blocks of the order did.
- **A temporary that holds an aggregate argument escapes.** The lowering passes an aggregate by value as the address of a temporary, and the analysis cannot tell that address from a pointer argument. So such a temporary lives from its stores to each block that the call reaches. That is correct, and it gives less sharing: most of the slots that escape are such temporaries.
- **A Win64 frame holds no homes of the parameters.** A procedure of `.Shared` pairing keeps its argument registers in the shadow space that its caller reserves above the return address ([../features/calling_conventions.md](../features/calling_conventions.md)), so its frame holds only its slots and spills, as on SysV. Until 2026-12-10 the frame held a home for each of the four integer and the four float argument registers, 64 bytes that no slot shared: the frames of `tests/dce_stack_rodata/lib.fm` were 96 and 80 bytes on Windows for 32 and 16 on Linux, and they are now the same.
- **A slot of the startup is not in the frame** (`FLAG_SLOT_STATIC`, [one_ir.md](one_ir.md), "Step 2, conventions, the startup and `--no-simd`"). It takes its own place in a block of static data, shares it with no slot, and the analyses above skip it.

## Refused forms

- **Scope numbers carried on each slot, compared in the allocator.** A pass can move an access out of the region of its scope, and the inliner would have to renumber the scopes of the callee.
- **One slot for two locals, chosen by the lowering.** It shares only by scope, not by liveness, and a pass then sees two locals with two layouts in one slot, which stops SROA.
- **Reading the AST in the allocator**, as `color_proc_stack_slots` does. The selection must not read the AST ([one_ir.md](one_ir.md)).
- **A minimum size of 64 bytes**, as in the AST backend. The locals and the temporaries of the arms of a dispatcher are small, and they made its frame: `ct_eval_expr` had 5,280 bytes.
- **A bit set for each block and each slot**, solved to a fixed point. Its cost grows with the blocks times the slots. For slots of every size, it was 1.6% of a debug compile.
- **The first free place in the order of the values**, checked against each slot of each place. Its cost grows with the cube of the slots: for slots of every size, it was 22.3% of a debug compile, and the compile cost 56.5% more.
- **A walk of the analysis over the instructions.** The allocator already reads the operands of each instruction. A walk of its own read each instruction again, for about 100 machine instructions each in the code that the compiler makes of it: about 1% of a debug compile.

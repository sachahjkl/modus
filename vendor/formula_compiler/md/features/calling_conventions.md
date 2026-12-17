# Data-driven calling conventions

## Purpose

Calling conventions belong in typed data, not scattered booleans (`is_c_conv`, `is_contextless`, `is_win64`) and duplicated register tables across the checker, codegen, and assembler. One `Abi_Descriptor` record describes how a procedure receives arguments, returns values, preserves registers, passes the implicit context, handles variadic arguments, and exits its frame.

## Design

### Stage 1: Internal `Abi_Descriptor` in the compiler

Every procedure and procedure type carries a single typed `Calling_Convention` enum value, never parallel booleans. The backend resolves `Calling_Convention` to a static `Abi_Descriptor` table entry:

- `architecture`: target ISA (`Architecture :: enum { X86_64, Aarch64 }`). The registers of both share one enumeration (`Abi_Register`, `abi.Register`): rax to r15 are 0 to 15, xmm0 to xmm15 and v0 to v15 are 16 to 31, x0 to x30 are 32 to 62, so the set of preserved registers holds 64 bits.
- `integer_arguments`, `float_arguments`: ordered register sequences (`[MAX_ARGUMENT_REGISTERS]Register` + counts).
- `slot_pairing`: `.Independent` (SysV AMD64: integer and XMM indices advance independently) or `.Shared` (Win64: slot `k` uses integer register `k` or XMM register `k`).
- `integer_returns`, `float_returns`: return register sequences.
- `preserved_registers`: callee-saved register `bit_set` covering both general-purpose and XMM registers.
- `shadow_space`: caller-allocated home space in bytes (`32` on Win64, `0` on SysV).
- `stack_alignment`: required stack alignment at call entry (`16`).
- `aggregate_rule`: `.Power_Of_Two_Or_Indirect` (Win64), `.SysV_Eightbyte` (SysV AMD64 classification of mixed float/integer eightbytes), `.Stack_Block`, `.Always_Indirect`, or `.Aapcs64` (a homogeneous aggregate of up to 4 floats in the float registers, another composite of at most 16 bytes in up to two integer registers, a larger one by the address of a copy).
- `indirect_return_mode`: `Indirect_Return_Mode` — `.Hidden_First_Integer_Argument` (consumes slot 0; shifts shared slots on Win64, shifts only integer slots on SysV), `.Dedicated_Register`, or `.None`, plus `indirect_return_in_return_register: bool`.
- `context_mode`: `Context_Mode` — `.Implicit_Register` (`r15` when the call graph uses context) or `.None`.
- `variadic_arguments_rule`: `Variadic_Arguments_Rule` — `.None`, `.SysV_Al_Xmm_Count` (`al = xmm_count`), or `.Win64_Shadow_Mirror` (mirror XMM variadic arguments into paired integer register slots).
- `return_kind`: `Return_Kind` — `.Return`, `.Interrupt_Return`, `.Syscall_Return`, or `.Naked`.

Stage 1 changes no language syntax and emits identical machine code bytes for existing conventions (`"formula"`, `"contextless"`, `"c"`, `"sysv"`, `"win64"`).

### Stage 2: User-defined conventions (`proc #abi(Descriptor)`)

Once Modus or the standard library needs custom conventions (`Preserve_All` for cold error/log/allocator paths, `Modus_Syscall`, `Interrupt`, or VM interpreter conventions pinning `pc`/`sp`/`vm` in `r12`/`r13`/`r14`), expose `abi.Calling_Convention` in `std:sys/abi` and `proc #abi(Descriptor)` in the language:

- Compile-time evaluation reads the constant `abi.Calling_Convention` record with zero runtime overhead.
- **Structural type identity**: two procedure types with identical canonical `Abi_Descriptor` fields share the same `Type_Id`. Built-in conventions (`"win64"`, `"sysv"`, `"c"`, `"contextless"`, default Formula) are predefined constants of the same struct, so `proc "win64" (...)` and `proc #abi(abi.Win64) (...)` are identical types.
- **Escape hatch**: if a future ABI exceeds the declarative fields (for example custom per-argument placement), a `#run (Signature) -> Call_Plan` callback produces the per-parameter assignment directly without adding a dedicated ABI sub-language.

The checker interns the built-in conventions once per target. It keeps the resulting IDs with the descriptor table that each worker copies. Several conventions can share one descriptor, so an enum value cannot serve as its ID. Only new descriptors from `#abi` need the shared lock.

## Selection in the IR

The selector (`src/backend/amd64/select.fm`) reads the descriptor of the procedure and of each callee; no code path names a convention. It emits each descriptor that the checker accepts.

- **Three forms of arguments.** No argument register: the stack block. `.Shared` pairing: slot `k` is integer register `k` or float register `k`, then the stack after the shadow space; an aggregate passes by value only under `.Power_Of_Two_Or_Indirect`. `.Independent` pairing: integer and float registers advance apart; `.SysV_Eightbyte` splits an aggregate in eightbytes, and another rule passes the address of a copy as a pointer argument.
- **One form of aggregate result in registers** (`abi_aggregate_return_registers`): the SysV eightbytes, or one integer register for a Win64 power of two. The callee writes the result to a buffer in its frame and loads the registers at the epilogue; the caller stores the registers into its destination after the call.
- **The allocator knows no convention by name** (`backend.Register_Convention`). It takes the registers that the procedure preserves, and for each call the registers that the call destroys: each register that the callee does not preserve, and each register that the call writes (rax, rcx, the argument and result registers, the target of an indirect call, rsi and rdi when there is no slot pairing). A value lives across a call only in a register outside that set.
- **The prologue saves each preserved register that the code writes**: the allocation, the scratch of the selection (rax, rcx, rdx, xmm0, xmm1), rsi and rdi when a string instruction runs, and what each call destroys. A register that holds the result at the epilogue is not restored. So `Preserve_All` and `.Interrupt_Return` save what they use, and a SysV procedure that calls a convention with arguments in r12 saves r12.
- **A cycle of register moves at a call breaks through a register that the call destroys**, or by an exchange (`xchg`, or three `xorps`) when none is free. A temporary outside that set can hold a value that lives across the call.
- **The return kind selects the exit**: `ret`, `iretq`, `sysretq`, or nothing for `.Naked`, which also has no prologue. The jump of the last `Return` to the epilogue falls through.
- **A procedure of `.Shared` pairing keeps its argument registers in the shadow space that its caller reserves** (decided by the owner on 2026-12-10), as the Microsoft x64 ABI intends: the caller reserves `shadow_space` bytes above the return address for the callee, and as the slots are shared, slot `k` has one home at `[rbp + 16 + 8k]`, for its integer or its float register. The prologue stores only the registers of the slots that hold parameters. The homes stay in the frame of the procedure, 8 bytes for each integer and each float register, only when `shadow_space` is less than 8 bytes for each integer register (a custom `#abi(...)`). A procedure of `.Independent` pairing keeps its rule: its parameters stay in their registers, or in homes of its frame when two of them share a place. Before, each Win64 frame held 64 bytes of homes that no slot shared ([../infrastructure/ir_stack_slots.md](../infrastructure/ir_stack_slots.md)).
  - **Each caller reserves the space.** A call of the selection reserves at least `shadow_space` bytes before it (`ssa_emit_call`, the `.Shared` path; the fast path of registers needs `shadow_space == 0`), and so do the stubs of a failed bounds check and of a trap (96 bytes, the place of the source above the first 48). The entry stubs reserve 32 bytes (`src/codegen/pe.fm`, `library/binary/pe/pe.fm`, the start of a COFF object in `library/binary/pe/object.fm`). A stub of a foreign procedure is a `jmp` that keeps the space of its caller. Windows and the UEFI firmware follow the ABI when they call the trampoline of a thread, a vectored handler, a window procedure or `efi_main`.
  - **A fiber starts with the space.** A new fiber enters `fiber_entry_trampoline` by a `ret`, not by a call, so its first frame puts the return address 32 bytes under the top of its stack on Windows (`FIBER_ENTRY_SHADOW_BYTES`).
  - **An `#asm` body that calls a procedure of `.Shared` pairing reserves `shadow_space` bytes above the return address**, as any caller of the ABI does. No `#asm` of the library calls a procedure.
- **A C variadic call** passes each argument after the fixed ones with the promotions of C, which the lowering applies (`f32` to `f64`, a narrower integer to 64 bits with its sign, a string to its data pointer). The selector classes it by its IR type, sets `al` to the count of vector registers (`.SysV_Al_Xmm_Count`), or copies a float into the integer register of its slot (`.Win64_Shadow_Mirror`).

Refused: one set of caller-saved registers for each procedure, from its own convention. A Win64 procedure then kept floats in xmm6 to xmm15 across a call to a SysV procedure, which writes them (`tests/call_clobbers_follow_the_callee.fm`), and a caller kept values in r12 across a call that passes an argument there.

## Subtle points and day-one invariants

1. **SysV AMD64 mixed aggregates**: passing `{ f32, f32, i64 }` places bytes `0..8` in `xmm0` and bytes `8..16` in `rdi`. Flat slot tables cannot express this; `aggregate_rule = .SysV_Eightbyte` keeps eightbyte classification explicit.
2. **Hidden indirect return interaction with slot pairing**: on Win64 (`slot_pairing = .Shared`), an indirect return consumes slot 0 (`rcx`) and shifts all subsequent integer and floating arguments by one slot. On SysV (`slot_pairing = .Independent`), an indirect return consumes `rdi` without shifting XMM slots.
3. **Variadic arguments**: SysV requires `al` to hold the count of XMM argument registers used; Win64 mirrors floating variadic arguments into their paired integer registers.
4. **Non-standard exits and frames**: interrupts (`iretq`, optional CPU error code on stack), syscalls (`sysretq`), and naked stubs (`return_kind = .Naked`) differ from normal `ret` frames and must be explicit in `Abi_Descriptor`.
5. **Architecture scoping**: a descriptor belongs to the architecture of its `architecture` field. The checker refuses a procedure with a body whose descriptor belongs to another architecture than the program (`abi_definition_check`): `proc "sysv"` in a program for arm64, `#abi(abi.Aapcs64)` in a program for amd64. A procedure type or a foreign declaration of another architecture passes, as it is no code of the program. A naked descriptor names no register and fits each architecture ([../infrastructure/backends.md](../infrastructure/backends.md), "Landing 2 as planned: the convention of AAPCS64").
6. **A read-only aggregate parameter passes on** (decided on 2026-12-11, for the place of an allocation). A procedure reads an aggregate parameter that it neither writes nor takes the address of in the memory of its caller (`FLAG_PARAM_IN_MEMORY`), and copies one that it writes or whose address it takes. So nothing writes that memory while the procedure runs, and the lowering passes it as it is, with no copy, to a callee of the convention of Formula or `contextless`, which follows the same rule (`lower_read_only_parameter`). A callee of a C convention gets a copy: C may write its own. Reason: `allocate_bytes_non_zeroed` passes its `Source_Place` of 40 bytes to the call through the allocator, and the copy, 16 IR instructions, took it past the 64 that the inliner takes from a callee that calls; the copy of an `Allocator` went too. A release build of `src/driver` runs 0.41% fewer instructions (`tests/aggregate_parameter_forward.fm`).
   - **A parameter that came in registers goes on from its home** (decided on 2026-12-11). The SysV prologue stores each eightbyte of such a parameter at a fixed place of the frame, and nothing writes it after. So the register path of a call reads an argument that passes the parameter on from that home, as it reads an argument in a slot (`ssa_parameter_home`). Before, only a slot took that path, and a string that passed on took the general path, which stages every argument of the call on the stack and loads it back: `check src/driver` ran 0.29% more instructions than before the parameters passed on, most of it in `body_lookup_local_binding`, which passes its name on. Now it runs 0.19% fewer (`tests/aggregate_parameter_forward_registers.fm`, for Linux: a call of Windows x64 stages its arguments in the shadow space).

## Refused forms

- **Separate hardcoded code paths per convention**: multiplying `if is_win64 ... else if is_sysv ...` branches across checker, IR, and codegen causes silent drift whenever a new convention or target arrives.
- **Stringly-typed ABI names in the backend**: string comparisons belong only at parse time when mapping `"win64"` / `"c"` / `"contextless"` onto predefined `Calling_Convention` values.
- **Custom ABI DSL**: declarative Formula structs plus `#run` cover every real ABI without inventing a second specification language.

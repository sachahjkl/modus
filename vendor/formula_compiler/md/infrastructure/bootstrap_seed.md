# Trusting-Trust Bootstrap Seed (`bootstrap/`)

## Purpose

The primary Formula compiler in `src/` is self-hosted in pure Formula ([selfhost.md](selfhost.md)). `bootstrap/` is the sole cold-start bootstrap chain for both x86-64 Linux (ELF64) and x86-64 Windows (PE32+), replacing the deleted C11 bootstrap compiler ([bootstrap.md](bootstrap.md)). An auditor inspects plain-text hexadecimal, assembly, and minimal Formula sources and builds the full self-hosted compiler without any pre-existing C compiler, assembler, linker, or external library.

## Syntax used by the compiler

The compiler and its tools enforce the same analysis policy as new code.
Keep the seed able to read the resulting source. Lower field shorthand to the
existing named initializer representation. Infer array literals from a known
element type or homogeneous elements. Reuse slice lowering when a fixed array
place binds to a slice parameter. Check each change by building the migrated
compiler through the cold chain and verifying the self-hosted fixed point.
Bind each type parameter by name. Include all bindings in the instance cache key:
the style analysis uses a map from names to token indices. A cache keyed only by
the first type can reuse a map with a different value type. For loop exits inside
expressions, discard temporary values before transferring control to the loop.
Do not maintain an expanded copy of the compiler or exempt whole source trees.

## Architecture of the Seed Chain

The seed checks one queued body at a time. Scope bindings live only until that body finishes.
Share one binding table across the queue. Each fresh body starts with a count of zero and writes
each binding before reading it.

The instance table needs room for every queued generic procedure. The old limit of 256 silently
disabled reuse for later instances. Repeated calls cloned the same bodies until the seed exhausted
its arena or its node table. Parsing and cloning share one checked node allocator.

```text
Plain text    hex0         hex2         m0           proto         bridge       seed         bootstrap      Self-hosted
hex0.hex  ──► hex0     ──► hex2     ──► m0       ──► proto     ──► bridge   ──► seed     ──► bootstrap  ──► build/formula-debug
(POSIX sh /   (397 B Lin / (1176 B Lin/ (4096 B Lin/ (16384 B Lin/ (262 KiB /   (1 MiB /     (src/bootstrap) build/formula
 certutil)     1536 B Win)  2560 B Win)  2560 B Win)  9216 B Win)   in proto)    in bridge)
```

### Stage 0: `hex0`

- **Sources**: `linux/hex0.hex0` + `linux/hex0.hex`, `windows/hex0.hex0` + `windows/hex0.hex`.
- **CLI**: `hex0 <input> <output>` on both platforms.
- **Semantics**: strips `#` and `;` line comments, ignores non-hex whitespace, pairs hex nibbles high-then-low, and writes raw bytes. On Linux, `open` creates `<output>` with mode `0755` (`0x1ED`). On Windows, `GetCommandLineA` parses quoted and unquoted arguments, and `CreateFileA` opens and creates files in binary mode to avoid shell pipe encoding issues.
- **Two text forms**: `hex0.hex0` holds byte-by-byte comments for human audit. `hex0.hex` holds pure hex pairs because Windows `certutil -decodehex` rejects `#` comments. Self-reproduction verifies `hex0(hex0.hex0) == decode(hex0.hex)`.
- **POSIX decoding**: `linux/bootstrap.sh` runs `LC_ALL=C awk` emitting octal escapes into POSIX `printf` instead of `awk printf "%c"` (which emits UTF-8 multi-byte sequences for bytes >= `0x80` under UTF-8 locales) and instead of non-POSIX `xxd`.

### Stage 1: `hex2`

- **Sources**: `linux/hex2.hex0` (1,176-byte ELF64), `windows/hex2.hex0` (2,560-byte PE32+).
- **Directives**:
  - `#` / `;`: line comments.
  - `XX`: hex byte pairs (strict superset of `hex0`).
  - `"..."`: raw ASCII string bytes.
  - `:label`: record `label = vaddr` in Pass 1.
  - `%label`: 32-bit LE PC-relative offset `i32(target - (vaddr + 4))`.
  - `!label`: 8-bit signed PC-relative offset `i8(target - (vaddr + 1))`.
  - `&label`: 32-bit LE `u32(target)` (PE32+ RVA or low-4 GiB address).
  - `@label`: 64-bit LE `u64(target)` (ELF64 VA or PE32+ 64-bit ILT/IAT entry).
  - `=HEX`: set current `vaddr` without advancing output file offset `pos`.
  - `^HEX`: zero-pad `pos` and `vaddr` up to a power-of-2 alignment boundary.
- **Why `=HEX` and `^HEX` exist**: PE32+ separates file offsets (`0x200`, `0x400`, `0x800`) from virtual RVAs (`0x1000`, `0x2000`, `0x3000`). Tracking `pos` and `vaddr` separately allows one identical linker core to emit both ELF64 and multi-section W^X PE32+ binaries cleanly, including cross-section RIP-relative IAT calls (`FF 15 %iat_ExitProcess`).
- **Fixed point**: because `hex2` is a strict superset of `hex0`, `hex2(hex2.hex0) == hex2` byte for byte on both platforms. Undefined symbols exit with status `2`.
- **Shared core**: `linux/hex2` and `windows/hex2` execute the exact same two-pass x86-64 core with a 32,768-slot open-addressed symbol table in a 16 MiB RW arena (`mmap` on Linux, `VirtualAlloc` on Windows).

### Stage 2: `m0`

- **Sources**: `linux/m0.hex2` (4,096-byte ELF64), `windows/m0.hex2` (2,560-byte PE32+).
- **CLI**: `m0 <defs> <input> <output>`.
- **Role**: single-pass symbolic macro expander written directly in `hex2` using labels and relocations. Records `DEFINE NAME BODY` lines into a 32,768-slot hash table and expands matching tokens into `hex2` output while passing strings, hex bytes, and `hex2` directives through untouched.
- **Shared instruction set**: `common/x86_64.def` defines human-readable x86-64 macros used by `proto.m0`.

### Stage 3: `proto`

- **Sources**: `linux/proto.m0` (16,384-byte ELF64), `windows/proto.m0` (9,216-byte PE32+).
- **CLI**: `proto [--pe] <input.fm> <output.hex2>`.
- **Design decision — emit `hex2` text instead of raw ELF/PE bytes**: `proto` writes symbolic `hex2` text (`:fn_name`, `%fn_name`, `:L<n>`, `%L<n>`, `:S<n>`) and delegates linking, forward-call resolution, branch patching, and padding to Stage 1 `hex2`. Passing `--pe` emits a W^X Windows PE32+ preamble and Win64 `kernel32.dll` IAT call wrapper (`wincall`), so Linux and Windows build `bridge` from the same Formula-0 compiler core.
- **Language surface (Formula-0)**:
  - `#module <name>`, `//` and `/* ... */` comments.
  - Top-level integer constants (`NAME :: 123`, hex `0x...`, char literals `'A'`, negative constants).
  - Top-level procedures (`name :: proc(a: T, b: T) -> T { ... }`, up to 6 SysV AMD64 parameters, recursive and forward calls).
  - Local declarations (`x := expr`, `x: T = expr`), assignments (`x = expr`), up to 256 locals per procedure.
  - Control flow: `if` / `else if` / `else`, `for cond { ... }`, `for { ... }`, `break`, `continue`, `return [expr]`.
  - Full expression precedence: unary `- ! ~`, multiplicative `* / %`, additive `+ -`, shifts `<< >>`, relational `< <= > >=`, equality `== !=`, bitwise `& ^ |`, short-circuit logical `&& ||`, string literals with escapes (`\n`, `\r`, `\t`, `\0`, `\\`, `\"`), `true`/`false`/`nil`.
  - Low-level systems intrinsics: `load8`/`store8`, `load32`/`store32`, `load64`/`store64`, `syscall(num, a1..a6)` on Linux, and `wincall(slot, a1..a7)` on Windows.
- **Closed-loop proof**: `tests/hex0_proto.fm` implements a complete `hex0` binary in Formula-0. Compiling it with `proto` + `hex2` and running it on `linux/hex0.hex0` reproduces Stage 0 `hex0` byte for byte (397 bytes).

### Stage 4: `bridge`

- **Sources**: `bridge/os_linux.fm` (or `bridge/os_windows.fm`) concatenated with `bridge/core.fm` (~4,160 lines of Formula-0).
- **CLI**: `bridge [--target linux|windows] -o <output.hex2> <file1.fm> [file2.fm ...]`.
- **Role**: Formula-1 compiler written in Formula-0 and compiled by `proto` + `hex2`. Adds multi-file lexing, structs, enums, slices, fixed arrays, strings, typed pointers, compound assignments, and direct ELF64 / PE32+ `hex2` output so `seed` can be written in structured Formula-1.

### Stage 5: `seed`

Resolve named types and inferred type bindings in compile-time equality comparisons.
Compare their type identities. The radix sort uses these comparisons to select an
insertion sort for small buckets. If the seed drops those branches, the bootstrap
compiler passes unsorted rebases to the PE writer, which rejects the image.

The seed uses raw integer offsets for array indices. It accepts an enum as an array bound only when its least value is zero.
The greatest value plus one gives the length, including gaps. Both declaration and body checking use this rule.
An unresolved bound must fail. Treating it as zero reserves no storage and skips the prefix sum over `[checker.Type_Kind]u32` in the runtime descriptor writer.

- **Sources**: `seed/os_linux.fm` (or `seed/os_windows.fm`) plus 11 shared compiler modules (`ast.fm`, `lexer.fm`, `parser.fm`, `loader.fm`, `checker.fm`, `checker_body.fm`, `x64.fm`, `codegen.fm`, `codegen_expr.fm`, `output.fm`, `main.fm`).
- **CLI**: `seed [--target linux|windows] build <root> -o <out>`.
- **Windows imports**: the seed links `kernel32.dll` and `ntdll.dll`. The latter
  provides the address wait and wake procedures used by `std:sync`. An unqualified
  foreign block uses `kernel32.dll`. Resolve a named block through its
  `#foreign` declaration in the same file. The seed accepts the system import
  library names `system:kernel32.lib` and `system:ntdll.lib` regardless of case.
  A reached procedure from another library remains an error.
  Deduplicate names within each DLL. Give each used DLL its
  own descriptor and terminated lookup and address tables. Keep `kernel32.dll`
  first, including the entry stub's `ExitProcess`. With no `ntdll.dll` imports,
  keep the single-descriptor layout byte for byte. The seed runners build
  `bootstrap/tests/seed_windows_imports` on both hosts and run it on Windows.
- **Conditional initializers**: the compiler uses braced `if` expressions with one expression per arm.
  Parse that subset as the existing ternary. Require the closing brace immediately after the value.
  The seed must reject a statement prefix rather than drop its effects.
- **`#caller_location` defaults carry the place of the call**: the checker puts a directive node with the token of the call where an argument is left out, and keeps the default in its operand `a`, which the code generator reads. The internal error of a procedure that the IR path refuses names the line of the compiler that refused it from that place; whether a procedure was refused comes from `Lower_Failure.refused`, so a zero place makes only the error poorer.
- **`#for` is parsed, not compiled**: a module that the compiler imports can hold a polymorphic procedure with `#for` (`hash_any_key` of `std:collections`, the parser of `std:command_line`) that `src/bootstrap` never calls. `seed` parses the header and skips the body into a `Stmt_Comptime_For` node, and its checker refuses that node if a reached body holds it, so `seed` never drops code in silence. *Refused:* unroll `#for` in `seed`, a second copy of the field and variant descriptors of the checker in the seed. The command line of `src/driver` needs `#for` and `#run` (2026-12-10), so `seed` builds `src/bootstrap` instead (below).
- **`#load` is a constant string, and a value that `seed` does not compute is an error** (2026-12-10). `seed` evaluates `#load(path)` to the bytes of the file, its path relative to the folder of the file that names it, as the compiler does; `string(#load(...))` is then a constant string (the export lists of `std:sys/windows`, which the writer of Windows reads). A constant that `seed` cannot evaluate (`#run`, a `#load` that it cannot read) and a directive with no value in `seed` in a reached expression are errors. Before, `seed` evaluated `#load` to nothing and typed the constant `int` with no value: the `bootstrap.exe` of the Windows seed read the export list of kernel32.dll at address 0 on its first import and stopped with an access violation and no message, while the `bootstrap` of Linux, which writes no PE file, did not read it. The seed runners build and run `bootstrap/tests/seed_load` and check that `seed` refuses `bootstrap/tests/seed_refuses`, on Linux and on Windows. *Refused:* keep `#load` out of the modules that `bootstrap` compiles: a rule that nothing checks, and the next use fails the same way.
- **A constant aggregate is written element by element, or refused at the element** (2026-12-10). `seed` writes into `.rodata` each element of a constant array or record: an integer, a boolean, an enumeration, a bit set, a f64 from a float literal, a string (its bytes, then their absolute address and their length; a `cstring` is the address), `nil`, a nested array or record from its literal or from a constant that it names. The address is absolute because `seed` writes no relocation of its image: an ELF of `ET_EXEC` at 0x400000, and a PE with no `DYNAMIC_BASE`, which loads at its base; the relocation `Rodata_Address` writes it once the place of `.rodata` is known. Each other element is an error at its place: a f32 or an integer as a f64, which `seed` cannot convert with no arithmetic of floats, a slice, a procedure or a pointer that is not `nil`, and an array or a record from a call. Before, `seed` wrote the bits of an integer for each element that was not an array or a record, and zeros when it did not evaluate it: a string read as an empty string, so the `bootstrap.exe` of the seed wrote `debug-1.exe` with an import of `.dll`, which Windows refused at its start (step 5 of [../features/windows_availability.md](../features/windows_availability.md)), and each refused form above built with zeros. The seed runners build and run `bootstrap/tests/seed_constants`, and check that `seed` refuses each program of `bootstrap/tests/seed_constants_refused`, on Linux and on Windows. *Refused:* refuse every constant array of strings: `start.PROCEDURES`, the list of the imports of the start, reads best as one.
- **`#force_inline proc` and `max(T)` in a constant are no Formula-2** (2026-12-10): `seed` reads `#force_inline proc` as no procedure, so each call of it is "expression is not callable", and it cannot evaluate `max(u32)` as a constant. The code that `bootstrap` compiles writes `proc` and `u32(0xFFFF_FFFF)`. The release build inlines a small leaf procedure with no directive: three procedures of `src/checker/flow.fm` lost `#force_inline`, and the cost of `check src/driver` stayed the same.
- **A typed note is parsed and dropped**: `@(command_line.Flag{short = 'o'})` on a field of `formula:commands` is a value that `seed` parses as an expression and keeps nowhere, as it keeps no other note.
- **No context defaults**: `seed` builds the base `Context` with its fields and reads `#add_context` and `#context_default`, but gives no field a default; `base:target` has `DEBUG :: true`. The compiler sets its own allocators, so `bootstrap` does not need them, and `debug-1` is built by `bootstrap`, which applies them.
- **Role**: Formula-2 compiler written in Formula-1 and compiled by `bridge` + `hex2`. Implements `#import` / `std:*` / `base:*` loading, `struct`, `enum`, `union`, `bit_set`, `distinct`, `switch`, `defer`, `#if`, `using`, `or_return`/`or_else`/`or_break`, multi-return, `proc{...}` overloading, and direct ELF64 / PE32+ emission without requiring any external linker.

The single-argument forms of `min` and `max` name integer limits or enum endpoints. Fold them in the seed before binary comparison lowering.
Compare enum members using the signedness of the base type. The signed storage slot preserves the bits of a high `u64` member, not its order.
The descriptor writer checks its allocation against `max(u32)`. Comparing against a missing second operand rejects valid tables.

### Bootstrap Compiler & Self-Hosted Fixed Points: `bootstrap -> build/formula-debug -> build/formula`

- `seed` compiles `src/bootstrap` into `build/bootstrap/stages/bootstrap[.exe]`: the commands of `formula:commands` (`src/commands`) with the smallest command line, `[--threads N] build <root> -o <path> [-O] [--cache <mode>] [--collection name=dir]`. The command line of `src/driver` reads its records with `#for` (`std:command_line`) and draws with tables that `#run` builds (`std:term`), which `seed` does not compile; `bootstrap` only builds `src/driver`. *Refused:* a test on a fact of `seed` inside `src/driver` (`#if compiler.HOST_OS == .Unknown`): a second path in the program that ships.
- `bootstrap --threads 1 build src/driver -o debug-1` and `debug-1 build src/driver -o debug-2` verify the debug fixed point (`debug-1 == debug-2` -> `build/formula-debug`).
- `debug-1 build src/driver -o release-1 --release` and `release-1 build src/driver -o release-2 --release` verify the release fixed point (`release-1 == release-2` -> `build/formula`).
- **Output layout and quiet negative tests (2026-12-11)**: `build/` holds only the three binaries developers invoke (`build/formula`, `build/formula-debug`, `build/formulatool`), while all seed and fixed-point intermediates live under `build/bootstrap/{seed,stages,verify}`. Seed unit and negative tests run under `--test` / `-Test` with captured output so a passing bootstrap never prints intentional error diagnostics.

## Security & W^X Binary Invariants

### Linux ELF64
- Base virtual address `0x00400000`, static `ET_EXEC`, zero libc, zero dynamic linker.
- Two program headers only: `PT_LOAD` (`PF_R | PF_X = 5`) and `PT_GNU_STACK` (`PF_R | PF_W = 6`).
- Zero RWX segments. All mutable buffers come from `mmap(PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS)`.

### Windows PE32+ (Defender-Clean Layout)
- Standard `ImageBase = 0x140000000`, `SectionAlignment = 0x1000`, `FileAlignment = 0x200`, `SizeOfHeaders = 0x200`, `Subsystem = 3` (Windows CUI), `DllCharacteristics = 0x0120` (`HIGH_ENTROPY_VA | NX_COMPAT`).
- Two sections only:
  - `.text` (`0x60000020`: `CNT_CODE | MEM_EXECUTE | MEM_READ`)
  - `.rdata` (`0x40000040`: `CNT_INITIALIZED_DATA | MEM_READ`, containing IDT, ILT, IAT, Hint/Name entries, and DLL names). Data Directory 1 points to the IDT and Data Directory 12 points to the IAT so the Windows loader resolves imports and keeps the IAT read-only afterward.
- Zero RWX sections. All code uses RIP-relative calls (`FF 15 <disp32>`) to IAT slots and preserves Win64 16-byte stack alignment plus 32-byte shadow space.
- Minimum mathematical size for a 2-section PE32+ with `FileAlignment = 0x200` is 3 sectors (`0x200` headers + `0x200` `.text` + `0x200` `.rdata` = 1,536 bytes).

## Refused Forms

- **Single RWX segment/section**: triggers W^X violations on Linux and Windows Defender heuristics on PE32+.
- **Putting `#` comments inside `windows/hex0.hex`**: `certutil -decodehex` rejects comments; keeping commented `hex0.hex0` alongside comment-stripped `hex0.hex` (verified equal by `hex0`) satisfies both `certutil` and human auditing.
- **Emitting raw binary ELF/PE directly from `proto`**: duplicates `hex2`'s label and relocation engine inside hand-written assembly and breaks text-level auditability.
- **Using a C compiler in the Windows zero-tool seed**: defeats the zero-installed-tools requirement on stock Windows.

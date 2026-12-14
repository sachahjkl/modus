# The bootstrap

Each module of the system is the output of a recipe ([recipes.md](recipes.md)). Each recipe names a builder, and each builder is the output of another recipe. The bootstrap is where that chain ends: the first builder, which no recipe made. This file states where the chain of modus ends today, where it is to end, and how a machine proves each step.

The terms Bootstrap seed, Toolchain seed, Self-hosting, Native compiler, Stage assembler and Diverse double compilation are in [`docs/glossary/code.md`](../../../docs/glossary/code.md).

## Purpose

A recipe proves that an output follows from its inputs and its builder. It does not prove that the builder is honest: a compiler with a fault, or a planted one, gives an output that matches its recipe. The answer of stage0 and live-bootstrap is a chain that starts from a seed small enough that a reader checks it byte by byte, and builds every compiler from source after it. modus takes the same answer, and the recipes of [recipes.md](recipes.md) make each arrow of the chain a value that a machine can build again.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": a build is deterministic, and its output is named by its hash.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "Objective", rule 2: reuse proven software where it fits. stage0 and GNU Mes exist and are proven.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "Objective", rule 3: no foreign interface in the system. A stage of the chain that runs as a module has no POSIX call: its port replaces each call of the host with the call form of the system.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "25. Take the gold, leave the debt": a port brings no compatibility layer, and a rewrite needs a reason that the foundations give.
- The host and native builds use the same Formula sources and module writer. The host compiler is a reference, not a proof of the seed.

## The decision: the trust root is a seed that runs on modus

The trust root of modus is the bootstrap seed: a module small enough to read, which runs on modus. Each stage after it runs as a module of modus. The chain reaches the compiler that builds the modules of the system, and its output replaces the toolchain seed of the lexicon of modus.

A guest Linux is not the trust root. The chain of stage0, Mes, tcc, gcc and LLVM in the guest builder was the objective before this decision. It put the Linux kernel of the guest and the initial archive of the guest, both built by the compilers of the flake, under each stage. The native chain puts the kernel of modus there for its first run only ("The seed, and who runs it", below), and the chain then builds that kernel too.

## The chosen form

### Native stage inputs

The seed returns one integer. Later stages return a pair. The Formula call host passes the address of that pair before the declared arguments. Each stage entry stores the outcome and count there. The stage body keeps its register convention.

The signed image carries the seed module and the source texts as separate resources. The stage test lends each text to the recipe service by hash. Each new executable comes from the previous build. Only the test knows the reference hashes of the upstream outputs. The final ELF file is comparison data. The machine never executes it.

### Native proto

M0 reads the macro definitions and the Formula-0 compiler as M1 text. Native hex2 joins the expansion to the stage header. The compiler borrows the input, writes to the append buffer and uses the work buffer for its tables. It needs no file names or system calls. A syntax error unwinds to the stage entry without committing an output count.

The first comparison targets the same hex2 text as Formula's host proto. The two source files of the Linux bridge are data for this comparison. The checker reads the whole output and compares its BLAKE3 hash with the independent reference. This tests the compiler before changing the target of its generated programs. It does not execute the Linux bridge.

### Native bridge

The explicit `#stage` directive asks proto for a relocatable body instead of the host executable. Hex2 links the stage header, the bridge adapter and that body. The adapter supplies the five OS functions of the pinned Formula bridge core. Its input and output names refer only to the two lent buffers. The caller supplies the arena. A compiler error returns to the stage entry without publishing any bytes.

A compiler can exhaust scratch space before it knows the final size. Each retry at least doubles the work buffer up to the memory object limit. All attempts share one deadline. The service retries once for the exact output size. Only a `Too_Small` record for the work argument can request more scratch memory. The bridge arena is 64 MiB. A smaller stage does not pay for it.

The initial output estimate follows the largest measured expansion:
M2-Planet emits 2,152,753 bytes from 214,752 bytes. Rounding up to
eleven output bytes per input byte avoids compiling the entire unit
twice. The output count still determines the retry size.

The seed comparison orders the pinned files as in Formula's reference build. The output is the host-target hex2 text for seed. Running seed requires a separate target and adapter.

### Native seed

Bridge accepts the same leading `#stage` line as proto. Its stage driver emits the string runtime and procedures without the host entry. The seed entry supplies the global block and catches a fatal compiler diagnostic at any stack depth. The work request covers the 16 MiB global block, the compiler state and the 768 MiB arena from the pinned seed. The generated compiler uses multi-megabyte stack frames. Its stack grows down to the lower edge of the work mapping. The call host also needs page tables for the lent memory.

Seed reads a closed, sorted sequence of files from the pinned src and library trees. Each record has two little-endian 64-bit lengths, then the relative path and contents. Directory reads select only direct Formula children. A load can also read a text file. The root is `src/bootstrap`, as in the host build. The output is a Linux executable for hash comparison only.

### Native bootstrap compiler

The stages machine writes the checked driver realisation to its scratch disk. A second machine receives those exact bytes as a signed input. It checks them against the independent driver reference before it resolves `compile_module`. The reference gives the expected bytes, never the executable input. The scratch disk has exactly the size of the page-aligned driver. A short transfer cannot pass the comparison.

Seed builds two entry points from the same pinned checker, IR and backend. The reference entry builds a host executable. The stage entry compiles only the driver for modus. It uses the seed language subset because seed cannot parse the full driver or the error propagation syntax in module_build.

Hex2 links the stage header and entry first. Seed uses this template to write a module with separate code, constants and globals. Relative displacements survive loading. Pointers inside constant aggregates require explicit rebases. The template supplies no compiler code.

The bootstrap compiler borrows the driver files under the same vendor paths as the independent host build. Its memory comes from the work argument. A short output reports its full size. The comparison reads the complete driver module back from the recipe store before accepting its digest.

### Formula on modus

The host check has two independent roots. It runs the stage0 programs through `cc_amd64`. Separately, Formula's Linux bootstrap builds the compiler from its own seed. Two release generations must match. The rebuilt compiler and the installed compiler must produce identical system files. This check does not connect the stage0 programs to Formula on modus.

The compiler takes borrowed files in strict path order. A missing file stays absent. Explicit collections replace discovery on the host. A nested workspace inherits this input. The caller owns the output buffer. A refusal must leave that buffer intact.

The comparison runs an external SDK process on the console machine. It uses the library of Formula directly, without a guest or a file system. The process needs a separate budget because the checker reserves its tables before reading the first file. The build and its nested workspace each need a program arena. The interpreter and procedure arenas hold only temporary values.

The host supplies the same build programs, source files, collections and configuration values that it used. It also supplies the reference outputs. The compiler on modus executes each build program, including its nested workspace. The receiver accepts one file with the expected name and size. Each comparison checks all bytes and both BLAKE3 hashes.

Keep the paths relative to the repository. A checked operation can embed a source path in the read-only segment. Removing the source view prefix changes the length of that segment in the cryptography module.

The standard library linker (`std:binary/modus/linker`) runs on the host and in the comparison process. `std:arch/amd64/assembler` supplies the processor object. The linker maps the allocated sections of the Formula and processor objects directly to module segments. There is no dynamic loader, so an undefined symbol must resolve to one definition in these inputs. A relative reference needs no work at boot. An absolute pointer in data needs a rebase. The loader removes write access from relocated constants.

The kernel imports no symbol of the memory runtime. Linking that object adds unreachable code. The processor source stays separate because it changes stacks and instruction modes. The host and the process assemble the same source with the AMD64 encoder of Formula. Fixed-width relative branches let the assembler resolve labels without iterating on branch sizes. The startup code for other processors runs at a fixed physical address. Its absolute addresses are offsets from the start of the copied block, not rebases.

The comparison checks the Formula object and the processor object separately, then links the native results. The host disassembles the relocated text with its original symbol boundaries.

The reference is the ordinary console or desktop image. Putting the comparison process in that image would make it contain its own reference. A second image starts the comparison process. It keeps the native module bytes and links the kernel before building the system description. The host supplies only the test signature and public key. The process verifies that signature against its own description before it writes the image. No signing key enters the machine.

The desktop includes the outside module `formula_builder`. Its compiler collections and source paths differ from those of catalog modules. Keep its generated build program and its own collection bindings in the closed source table. Reusing the host binary hides a missing compiler dependency. The builder checks the signed image against its input. The host compares the flushed disk byte for byte.

### The second desktop generation

A comparison of two runs on the console does not test the first desktop as a builder. The test desktop therefore carries the build process as one extra signed module. Each generation copies this process from its running image. The process contains its sources and tools, never a copy of the disk that contains it. It rebuilds all 51 desktop modules.

The producer console supplies the target resources, module references and test signature as signed inputs. On the first desktop these inputs come from the running image itself. The test key stays outside the machine. The host checks both flushed disks byte for byte and boots the second disk. This proves a fixed point of the desktop, not a bootstrap of chibicc or of the comparison process.

The compiler is a separate output. The host builds the pinned Formula driver for modus with its CLI. The comparison process builds the same driver directly from a closed source table. Both builds use the same relative source paths. The process compares the two modules before it builds the console. Only a module identical to the CLI reference can run in the comparison process. The loader maps that module and calls its compile export with the same inputs and a separate output buffer. The second generation must equal the first byte for byte and by BLAKE3.

The first generation remains mapped after the fixed point. It interprets the build programs for the modules, kernel and EFI program. Only the initial compiler build calls the embedded compiler. Each call supplies its own closed source table and requests one named output.

The second generation runs as a recipe in the comparison process. Its builder hash names the verified first generation. A manifest hashes each path and its bytes separately in source table order. It also covers the source root, standard library path and build mode. The test starts with an empty private store. Cache-only must miss. Prefer-cache must invoke the loaded compiler exactly once. A fresh index over the same store must recover the output without a builder. This test grants no execution of an arbitrary recipe inside the recipes service.

Both builders put the EFI file in the same FAT32 layout. The volume uses a fixed date. The comparison includes directory entries, allocation tables and unused sectors.

Only the comparison image starts `formula_probe`. It grants the process the scratch disk, never the data disk. QEMU creates an empty scratch disk of the reference volume size. The process writes the verified native volume through the block ring and flushes it. After shutdown the tool compares the disk with the reference and starts a second machine directly from the disk. Its data and scratch disks live in a separate folder so startup cannot truncate the boot volume.

A machine run measures elapsed time on the host from preparation through shutdown. The host timestamps the transitions between stages. Native intervals use the clock of modus, including the cost of checking each output. Worker durations overlap, so their sum is not the elapsed time. The comparison never rejects a build for its speed.

The compiler of a module and the builder of an image have different inputs. The latter also needs the module descriptions, import hashes, resources and image layout. A matching module does not prove that the image matches. A fixed point of the compiler does not prove its origin either.

The current Formula seed chain is hex0, hex2, m0, proto, bridge, seed and bootstrap. It needs no C compiler. Each stage needs a native execution and a byte comparison before it can replace the corresponding reference. The earlier C and Odin work below records the previous design.

### Native C compiler

The separate C branch starts at the same native M0 and hex2. The ELF
version of cc_amd64 is a reference, never an input executable. M0 reads
the pinned stage0-posix compiler with a stage entry in place of its file
and process operations. The code stays read-only. Each invocation copies
the primitive types and globals into its own lent work buffer. Relative
addresses in that table remain valid at the new base.

The first input is the eleven source files of M2-Planet in the order of
the upstream AMD64 bootstrap. Compare the entire M1 output with the
independent run. Both versions of M2-Planet use the same stage entry.
Its assembly definitions bind the four bootstrap libc operations to lent
buffers. Loads of data addresses use the writable copy of the data suffix.
Function addresses still name the original executable segment. The first
generation uses the AMD64 definitions of stage0. Later generations use
those of M2libc because the compiler now uses a separate locals register.
A cache hit is not a second compilation. Read the first module before
the second compilation. Run M0 and hex2 again in build-only mode and
compare the two complete module files. The existing chibicc seed remains
outside this proof.

The input comes from stage0-posix 1.9.1 (GPL-3.0-or-later). Its compiler
sources are test inputs, not desktop resources. The port reverses the
output list before printing it. The upstream recursive printer used one
stack frame per instruction and exhausted the stack on M2-Planet.

The next compiler needs floating-point types. M2-Planet cannot parse the
`long double strtold` declaration of the thin libc. Changing that type to
an integer changes the contract. Keep the Mes compiler stage instead.

The Mes translation unit follows the file order of GNU Mes 0.28
`kaem.run`. The configuration selects its own libc. A separate M2 entry
selects preprocessing and the AMD64 Linux macros of the reference build.
These macros select source code, not a Linux execution environment.
Compare the assembly with the upstream M2 run on the same joined input
before binding the runtime to native operations.

M2 splits each macro argument at the equals sign. Copy these strings
to the stack so the executable segment stays read-only. Mes reads
the pinned `mes/module/mes/boot.scm` from a closed stage archive.
A record named `stdin` selects `MES_BOOT=boot.scm` for the Scheme test.
The compiler archive supplies mescc, its Scheme modules, nyacc and C
source instead. Each open gets a separate cursor. The only writable
path is `result.M1`, backed by the stage output. No path reaches the host.
Compile the archive reader with Mes itself. This keeps file lengths,
duplicate checks and port state in C rather than assembly.

M0 cannot read the hexadecimal immediates that mescc writes. Build
M1-macro and the C hex2 linker with the reproduced M2 compiler.
Both use the unbuffered bootstrap libc. The linker needs preprocessing
for its format constants, so give it the same compiler entry as Mes.
One read-only input is enough. Each open rewinds it for the next pass.
Only standard output contributes bytes. Standard error carries the
linker's warning about base zero, which a position-independent module needs.

Check the expansion against upstream M1 and the complete module against
upstream hex2 before running it. A stage entry calls the mescc symbol
and appends the whole return register. This checks execution, including
the high bytes, independently of the Scheme interpreter.

The compiler receives a NUL-terminated argument vector as a recipe
input. The input selects the unit, include roots and target macros.
The executable stays identical across units. The TinyCC AMD64 source
uses a separate declaration and assignment for the stack temporary.
Check the entire translation against an independent Mes build before
linking it.

The signed image selects compiler workloads by content hash. The fixed
minute expired during both M2 self-compilation and the mescc probe on
a busy host. Include M2, Mes and the Scheme sources as well as TinyCC.
Use the largest matching input once. Repeating an input gives no extra time.
The AMD64 generator and its headers took 28.39 seconds for 379,216
bytes on the host and 344.46 seconds in modus. Budget one second
per KiB of the signed workload
in addition to the usual build time. Retries share the same deadline.
An untrusted recipe cannot increase its time by padding its input.

All ten TinyCC units share one signed source archive. A separate
argument record selects each source. Compare every output before
accepting the set. Diagnostics from the pinned mescc on tccpp and
tccelf use both standard streams. Only result.M1 is assembly. Handle the diagnostic
write separately and require both a successful exit and the output
digest. A matching assembly is not a test of the linked compiler.

Link the ten units with the Mes library built for TinyCC and the Mes
abort routine. Keep header helpers and string labels local to their
unit. The conditional expression in put_got_entry and its enclosing
if have distinct joins even though mescc gives them the same name.
A linker that chooses the first or last definition miscompiles one path.

Use the library entry tcc_compile_string. No command line or path is
needed. The Mes AMD64 backend leaves rbx free. Use it for the distance
from the read-only data template to its copy in work. Rebuild address
initializers there with full pointers. Replace system calls with a
bounded heap in work. Unwind an error to the saved stage stack.
The first execution check accepts only self-contained text without
relocations. Compare all code bytes before calling the result.

M2 emits absolute pointers for two static arrays. An address inside the
reference executable cannot name the writable copy in a stage. Bind
both pointers to their storage labels after copying the data suffix.
The assembly digest fixes the set of initializers for this port.

The stage test rereads the earliest outputs after building the driver.
Its store reserves one boot volume for inputs and one for intermediate
outputs and metadata. The 64 MiB desktop test disk evicted six records
during the driver build with Mes present.

GNU Mes 0.28 can parse floating types but cannot preserve their values
in the AMD64 code it emits. Compiling a function that returns `1.75`
produces an integer move of `1`. The next candidate is the pinned TinyCC
bootstrap, which enables floating support after the integer stages.
Its AMD64 generator initializes `SValue tmp = vtop[0]`. For a 42-byte
record this initializer stores only a pointer. Declaring the record and
then assigning it emits five eight-byte copies and one two-byte copy.
This distinction matters even when mescc exits successfully.

## Historical design of the C and Odin chain

### Two tiers

1. **Tier 1: the host build.** The flake builds the system on a Linux host. The release workflow publishes the realisations of its outputs to the object cache, signed by the publisher of the system. Its one binary input is the toolchain seed.
2. **Tier 2: the native chain.** The bootstrap seed and each stage after it run as modules of modus, each stage as a recipe, up to the native compiler. Its one binary input is the bootstrap seed. The outputs of tier 2 and of tier 1 are compared ("The checks", below).

### Self-hosting of the tool

`modustool` builds `modustool`:

1. The current tool builds the source of `tools/modustool` into an isolated directory `stage1/modustool` (N₁).
2. `stage1/modustool` builds the same source into a second isolated directory `stage2/modustool` (N₂) with identical deterministic flags (`-use-single-module`, `-source-code-locations:filename`, `-define:TOOL_BUILDS_ITSELF=false`, `-Wl,--build-id=none`, and `NIX_LDFLAGS` cleared).
3. The check compares the BLAKE3 hashes of both binaries (H₁ == H₂) and reports the exact byte offset of the first divergence if they differ.

The compiler of both builds is the compiler of the flake. So the check proves that the steps of the tool are a function of its source, not of the tool that ran them or the directory that staged them. It does not prove the compiler; the chain below does. The command is `modustool self-host` ([`docs/TOOLS.md`](../../../docs/TOOLS.md), "The self-hosting check").

The tool is a program of the host, and it is not a builder of tier 2: on modus, a module recipe runs the native compiler and the assembler as modules, with no tool.

### The self-hosting of the C compiler

`modustool c-self-host` proves that `chibicc` builds itself through the assembler of modus ([c_compiler.md](c_compiler.md), [assembler.md](assembler.md)):

1. **Stage 0.** clang compiles the C files of the outside source of `chibicc` (its sources with the patches, the entry `compile.c`, the thin libc and the table of its include files) with the flags of a module, and the tool links and converts them as a module, with the one export `compile_record_at`.
2. **Stage 1.** Stage 0 compiles each C source of that folder and `self_host/bytes.c`, 14 sources, each into one assembly unit. The texts, then `self_host/jump.s`, are one text; the assembler of modus writes the module of stage 1.
3. **Stage 2.** Stage 1 compiles the same 14 sources, and the assembler writes the module of stage 2 of their texts.
4. **The check.** Stage 1 gives the text of stage 0 for each source, and `blake3(stage 1) == blake3(stage 2)`. When two texts or the two modules differ, the command names the first source and the first byte.

The tool runs each stage on the host: for each source, a copy of the segments of the module in fresh memory, rebased at its place, and one call of its export with the record of `compile.c`. The host test `chibicc_builds_itself_to_the_same_bytes` (`tools/modustool/commands/build.fm`) runs the same chain, and first gives stage 0 a source that it must refuse, and two units that the assembler must refuse as one program. The machine test part `bootstrap` (`bootstrap_probe`, `tools/modustool/commands/bootstrap.fm`) runs the same chain live on modus and matches the hash of the host.

- **Why stage 0 is a module too.** The same loader runs the three stages, so a difference between stage 0 and stage 1 is a difference of the compilers, not of the ways they were run.
- **Why the texts of stage 0 and of stage 1 must be equal.** The two are the same source of `chibicc`, one compiled by clang and one by `chibicc`. A different text names a fault of `chibicc`, of the thin libc or of the assembler at its first byte.
- **What it does not prove.** Stage 0 comes from clang, and the assembler and the loader come from the Odin fork and LLVM. In tier 2, the `chibicc` of the chain replaces stage 0, and the stage assembler replaces the assembler for the first build ("The native chain", below).

### The seed, and who runs it

The seed is the module `hex0`: a pure function that reads hexadecimal text with comments in memory that its caller lends, and writes the bytes in a second lent memory. Its source is `src/bootstrap/hex0/hex0.hex0`, a commented hexadecimal file, one line for each instruction and for each field of the module file, beside its `module.lex` (`target = .Hex0`, `form = .Callable`, `category = .Service`). The folder `src/bootstrap` holds the seed and the ported stages.

- **Why a module and not an ELF file.** The loader of modus reads module files only ([`docs/MODULE_CONTRACT.md`](../../../docs/MODULE_CONTRACT.md), "1. The module file"). So the seed holds a header of 48 bytes, the table directory, one code segment, one export, the function description of that export and its strings. The file is 619 bytes, of which 141 are code; the `hex0-seed` of stage0 is 229 bytes, of which 120 are its ELF header.
- **The layout of the seed.** The directory has 8 entries, to the table Strings. The tables Segments, Exports and Functions each hold the empty record 0 and one record. Each record leaves out its fields after the last field that is not 0: a Segment of 36 bytes, an Export of 12 and a Function of 93, to its three directions. The format reads a missing field as 0, so these are records of the format, not a second form. The code follows the strings with no padding: a loader copies a segment into its memory, and no reader needs a segment on a page of the file. The seed has no table Documentation: the comments of its source are its documentation.
- **The file is made twice.** The tool reads the source with its own reader of the same rule (`tools/modustool/commands/bootstrap.fm`), and the build then runs the module on its own source on the host: it must give its own bytes, and nothing more. A reader that checks the source line by line checks the file.
- **Why a pure function.** The seed and each stage of the chain take bytes and give bytes, with no handle and no call of the kernel. A stage of stage0 that calls `read`, `write`, `open`, `brk` or `exit` of Linux gets, in its port, reads and writes of lent memory (`source`, `output`, `work`) and a return with a count. No POSIX layer is written.
- **Why the seed checks itself.** The seed reads its own source and gives its own bytes. A reader checks the source line by line; any program that reads hexadecimal (`xxd -r -p`, a person with the table of the opcodes) gives the same bytes.
- **Who loads it.** The seed is a described module (`src/bootstrap/hex0/module.lex`, `target = .Hex0`) of each boot image, named by its hash in the signed system description (property 17). A recipe of the service `recipes` runs each stage in a call host with no grant and no clock, and lends its input, its output and its work memory ("The stage form", below).
- **The reference runs of the seed.** Given `AMD64/hex0_AMD64.hex0`, `hex1_AMD64.hex0` and `kaem-minimal.hex0` of stage0-posix, the seed gives the bytes that the upstream `hex0-seed` gives on the host; the first is the upstream `hex0-seed` itself. The upstream reader also takes `G` and `g` as a digit of the value 16, a fault that no text of stage0 meets; the seed takes `0-9`, `A-F` and `a-f` only.

### The stage form

Each stage of the chain is a module with no entry, no import and no grant, and one export:

```
<stage>(source: Bytes Read, output: Bytes Append, work: Bytes Change) -> Integer
```

- **The answer.** The stage appends its output to `output` by the rule of a Bytes Append parameter ([`docs/MODULE_CONTRACT.md`](../../../docs/MODULE_CONTRACT.md), "Tables and bytes as parameters"): it writes no byte at or past the capacity, and the count grows by the whole answer. The integer is the count of the bytes of the answer. So a caller that lent too little memory learns the size, and calls again with that size.
- **The caller-lent work buffer.** `work` is a zero-initialized `Bytes Change` buffer that the caller lends for scratch state: label tables in `hex1` and `hex2`, macro tables and bump arenas in `M0`, `M1` and `M2-Planet`. A stateless stage (`hex0`) ignores `work`. A stage that needs more work bytes than `work` holds refuses the call with `Argument_Refused` and an error record (`Too_Small`, unit `Bytes`, argument 3, limit the bytes needed). Because all mutable state lives in `work` or on the stack, every hand-written and hex-assembled stage (`hex0`, `hex1`, `hex2`, `M0`, `M1`) has **one RX segment** (`{.Read, .Execute}`), zero writable segments, and zero rebases: the loader never maps RWX memory and never rebases a pointer.
- **A stage that cannot fail has no error record.** The seed takes each text: a byte that is not a digit is no part of the file. A stage that can refuse its text or its work size (a `work` buffer too small in `hex1`, a label that `hex2` does not find, a sentence that M2-Planet does not parse) gives its call outcome and an error record, with the same three parameters.
- **Several files are one text.** `hex1`, `hex2`, `M0` and `M1` read their files one after the other as one stream, so a stage recipe lends them one text: the blobs of its inputs, in the order of their names. The step `catm` of stage0, which joins files, is then no stage, and `kaem`, which runs the steps, is replaced by the recipes. A recipe orders its inputs by name already, so a second order in its arguments would be a second list of the same inputs.
- **The stage builder.** A recipe whose builder hash is `stage_builder_hash()` (the BLAKE3 key of the context `"modus builder stage v1"`) runs a stage. Its input named `stage` is the module of the stage, and its other inputs, all blobs, are the text. The service `recipes` starts the module in a call host with no grant and no clock, as it starts `c_compiler` for the native C builder, lends the text, the output and a fresh zeroed work buffer in three memory objects, and keeps the output as one blob. The stage is an input and not the builder hash, so a stage that an earlier recipe built is named as any other input, and a realisation names it.

**The circularity.** The boot program, the kernel, the loader, the call host and the service `recipes` are built by the toolchain seed, the compilers that the chain must replace. At the first run of the chain they are trusted, as the Linux kernel of the guest was trusted in the guest chain. The design breaks the circle in three steps:

1. **The trusted code only moves bytes.** Each stage is a pure function of its inputs. To change an output in silence, the kernel or the service must recognise one stage among the others and give a false output that the next stage accepts.
2. **A second machine gives the same texts.** Each intermediate output that does not depend on the platform is a text: the output of `hex0` for one input, the M1 text of M2-Planet, the M1 text of `mescc`, the assembly text of `chibicc` and of the native compiler. The upstream stages on a Linux host (the reference runs) and the native compiler built by clang on the host give the same texts from the same inputs. A planted toolchain must then falsify the runs of two systems that share no code, in the same way.
3. **The chain rebuilds what ran it.** The native compiler builds the boot program, the kernel, the loader, the call host and the service `recipes`. The image that they make runs the chain a second time, and the second run gives the same native compiler and the same image. After that fixed point, no byte of the code that runs the chain comes from LLVM. The trust left is the processor, the firmware and the seed that a reader checked.

### The native chain

Each arrow is a recipe. Its builder is the stage before it, its inputs are the source of the next stage by hash, and its output is a tree.

| Stage | Source | Output on modus | What it needs from modus |
|---|---|---|---|
| `hex0` | the seed, a commented hexadecimal file | its own bytes, then `hex1` | Lent input and output memory |
| `hex1`, `hex2` | stage0-posix, ported | `hex2`: the linker of labels, with the module header as a hexadecimal template, as `ELF-amd64.hex2` of stage0 is for ELF | The same |
| `M0`, `cc_amd64`, `M2`, `M1` | stage0-posix, ported | the macro assembler and the first C compilers | The same |
| `M2-Planet` | stage0-posix, with `M2libc` for modus | a compiler of a subset of C that writes M1 text | An arena of its budget in place of `brk`, and a table of the input files in place of `open` |
| `M1-macro` and `hex2` | stage0-posix, built by M2-Planet | AMD64 modules from the M1 text of `mescc` | Rewind the input for each linker pass |
| `mes` and `mescc` | GNU Mes and nyacc, built by M2-Planet | a Scheme interpreter and a C compiler in Scheme that writes M1 text | The same, and the memory of a Scheme heap |
| `TinyCC` | the pinned C units built by `mescc` | AMD64 machine code | The Mes C library |
| `chibicc` | the outside source of [c_compiler.md](c_compiler.md), built by `TinyCC` | assembly text of modus | The thin libc of `chibicc` |
| Stage assembler | a C program of the system, built by `mescc` | module files from assembly text of modus | Lent memory |
| Native compiler | a C program of the system, built by `chibicc` | assembly text of modus for each module of `src` | An arena, and the table of the source files of a module |
| `assemble` | the module of [assembler.md](assembler.md), built by the native compiler | module files; it replaces the stage assembler | Lent memory |
| The image of modus | `src`, built by the native compiler and `assemble` | the boot image | The recipes of the modules ([module_descriptions.md](module_descriptions.md)) |

- **Why `mescc` and not a C compiler of our own after M2-Planet.** M2-Planet compiles a subset of C that `chibicc` does not fit: `chibicc` uses unions, compound literals and variadic functions. `mescc` compiles the ten TinyCC units but truncates floating constants. TinyCC must supply floating-point support before compiling `chibicc`.
- **Why a stage assembler.** `assemble` is an Odin module, so the native compiler must exist before it. The C stage needs an assembler of the text of modus before that point. The stage assembler is that program, used for the stage that builds the native compiler and `assemble`. It is small: the assembler of the system is 3,424 lines of Odin, measured on 2026-11-30.
- **Why the stage assembler is not a second writer.** [first_compiler.md](first_compiler.md) refuses a second writer of the module format because two writers drift apart. The stage assembler and the module template of `hex2` run only in the chain. The check of the chain gives each text of the C stage to both the stage assembler and `assemble`, and refuses a different byte. So a drift is a failed check, not two formats.
- **The stages of stage0 keep their source.** The port of each stage changes its input and its output only, as the patches of `chibicc` do. Each change is a patch beside the upstream source, so a reader sees what the system changed.

### Historical constraints of the Odin backend

The compiler of modus today is the Odin fork and LLVM 18. Both are C++. The Odin compiler is 167,645 lines of C++14, of which the LLVM backend is 42,599 lines (upstream `master`, measured on 2026-11-30); the rest is its front end, about 125,000 lines. So a backend of Odin with no LLVM inside the upstream compiler still needs a C++ compiler. LLVM also blocks the reproducibility: the build uses LLVM 18.1.8 with one upstream commit, because the stock LLVM 22.1.8 gives other bytes from one input in two passes ([infrastructure/llvm_of_the_build.md](../infrastructure/llvm_of_the_build.md)).

The source of modus to compile is 606,617 lines of Odin in `src`, with no test file (2026-11-30). It imports `base:` and `modus:`, never `core:`, except the copy of the cryptography of Odin. Its files use `intrinsics.` (337 files), `where` clauses (386), `#force_inline` (139), atomic procedures (139), `bit_set` (89), `volatile_` procedures (86), parametric types (83), `cpuid` (40), `i128` and `u128` (31), `#simd` (12) and `#soa` (0).

**(A) The C++ route of live-bootstrap, native.** `mescc` → TinyCC → gcc 4.0.4 → gcc 4.7.4, the last gcc in C → gcc 10 with `g++` → gcc 13, then LLVM 18 with its commit, then the front end of the Odin fork.

- Foreign code to build: of the order of 5 million lines. gcc 4.7.4 is about 1.5 million lines of C, `cc1plus` and `libstdc++` of gcc 10 or 13 about 2 million, LLVM 18 for x86-64 only about 1.5 million lines of C++, and the Odin front end 125,000. These are orders of magnitude from the sizes of the archives, not counts.
- What modus must give: a C library of the size of musl (about 90,000 lines) for `cc1`, `cc1plus`, `libstdc++` and LLVM: `stdio` over paths, `mmap`, `getenv`, the locale and `wchar`, the time; an assembler of all that gcc writes (the `.cfi` directives, the sections, AVX), or a port of GNU `as`; a recipe in place of each build of `make`, `configure` and `cmake`, with each generator program of gcc and TableGen of LLVM as a module that the recipe runs.
- Run: tens of hours on one core for one pass, and more than 1 GiB of memory for one unit of LLVM under `g++`.
- Result: the exact toolchain of the release, so the hashes of the release are the comparison. But C++ stays a dependency forever, and the nondeterminism of LLVM stays on the trusted path.
- Against the properties: a C library of that size, with paths and an environment, is the compatibility layer that property 25 forbids and "A full libc first" of [first_compiler.md](first_compiler.md) refuses.

**(B) A compiler of our own for the Odin of modus.** The native compiler compiles the language that the sources of `src` and the `base:` packages that they import use, for the freestanding target of modus. It is written in C, so that `chibicc` builds it in the chain and clang builds it on the host. It writes the assembly text of modus, which `assemble` reads; it writes no module file.

- Size, estimated: a front end of 30,000 to 40,000 lines of C (the parser of Odin is about 6,500 lines; the type checker covers the parametric types, the `where` clauses, `bit_set`, the constants and the intrinsics that `src` uses), and a backend for x86-64 of 15,000 to 20,000 lines: an SSA form, a register allocator, the call form of [`docs/MODULE_CONTRACT.md`](../../../docs/MODULE_CONTRACT.md) section 4, the vectors of `#simd` on SSE and AVX2, the atomics, `i128`, the `volatile` accesses and the instructions of `cpuid`. A total of 45,000 to 60,000 lines, against about 5 million for (A). cproc and QBE compile C in about 20,000 lines; mrustc compiles Rust to C in about 130,000 lines of C++.
- It makes LLVM optional: an optimised build of the same source, compared by the machine tests and not on the trusted path. The nondeterminism of LLVM leaves the trusted path.
- It is checkable: the modus that it builds passes the machine tests of the full check, and the same source built by the native compiler from clang and by the native compiler from the chain gives the same bytes ("The checks", below).
- A new constraint on `src`: the sources of the system use the language that the native compiler compiles. The check of the build builds each module of `src` with it, and a construct that it does not know is a failed check. The tool, the outside modules and their `core:` stay with the Odin fork.

**The backend of (B): QBE, or a backend of our own.** QBE is a backend in C99 of about 12,000 lines, under the MIT license, and its stated goal is 70% of the speed of an optimising compiler in 10% of the code. It has no vector types, no atomic operations, no 128-bit integers and no volatile access, and it writes the assembly of GNU `as`. The `#simd` code of the system (the cryptography, the validation of UTF-8 of property 25), the atomics of 139 files and the `i128` of 31 files need all four. A patch of QBE for vectors touches its register classes, which hold integers and floats only. So the recommendation is a backend of our own, which writes the text of modus directly and takes the design of QBE (SSA, the copy elimination, its register allocator) as its published reference.

**(C) Other options.**

- **The Tilde backend of Odin.** Upstream `master` has no file of it (2026-11-30), and it is inside the C++ front end in any case.
- **A backend of the native compiler that writes C for `chibicc`.** It needs no backend of its own, but `chibicc` keeps each value on the stack and has no vector type, and the backend of our own replaces it later: a temporary form, which the rules of the project refuse.
- **A compiler of a subset of C++ for the Odin front end only.** The front end uses templates, overloads and references in 125,000 lines; that compiler is larger than (B), and LLVM still needs a full C++.
- **The Odin front end translated to C by hand.** A fork of 125,000 lines that the monthly releases of Odin move away from.
- **A compiler of Odin written in Odin.** It needs another compiler of Odin to start, which is the problem itself.
- **Diverse double compilation of LLVM with a second C++ compiler.** It needs a C++ compiler from the seed, which is (A).

**The recommendation: (B), with a backend of our own.** It is about 1% of the foreign code of (A), it removes C++ and LLVM from the trusted path, and it keeps the properties. The order of the work:

1. The front end and the backend on the host, built by clang, run by the tool as `chibicc` was ([c_compiler.md](c_compiler.md)), on one module first (`assemble`), then on each module of `src`, counted as the share of the modules that it builds and that pass their host tests.
2. The whole image of modus built by it passes the machine tests of the full check.
3. The native compiler built by `chibicc` on modus gives the same texts as the native compiler built by clang.
4. The measure of the release: the measure runs of `modustool screenshots` on the image built by the native compiler, against the image built by LLVM. When each time is at most 1.5 times the time of LLVM and no frame budget is missed, the release takes the native compiler. Plan value: 1.5 is the inverse of the 70% that QBE states as its goal for a simple backend. LLVM then stays as an optimised build that a developer runs.

**The measures that change the recommendation.**

- If the front end for the Odin of `src` passes 100,000 lines of C, it costs the size of the upstream front end, and the option to port that front end with a C++ compiler from (A) is open again.
- If the backend of our own stays past 1.5 times the time of LLVM on the measure runs after its register allocator, the release keeps LLVM, the chain does not cover the bytes of the release, and the choice between (A) and a release from the native compiler at a lower speed is open again.
- If a patch of QBE for 128-bit vectors, atomics and `i128` measures under 3,000 lines and its output passes the machine tests, QBE replaces the backend of our own.

### The checks

- **A fixed point at each stage that builds itself.** `hex0`, `hex2`, `M1`, M2-Planet, `chibicc` and `assemble` each build their own source to the same bytes as the stage that built them.
- **Diverse double compilation of `chibicc`.** `chibicc` built by clang (tier 1) and `chibicc` built by TinyCC (tier 2) each compile the 14 sources of `chibicc`. Require identical assembly and identical stage 1 modules.
- **Diverse double compilation of the native compiler.** The native compiler built by clang and the native compiler built by the `chibicc` of the chain each build the whole image of modus. The two images are equal byte for byte.
- **The fixed point of the whole system.** The image that the chain built runs the chain again; the native compiler and the image of the second run equal those of the first.
- **The stage assembler and `assemble`.** Both assemble each text of the C stage, and the module files are equal.
- **The reference runs.** The texts of the native stages equal the texts of the upstream stages that run on the Linux host from the same inputs.
- **The check compares outputs, never labels.** The check reads the realisation of each recipe of the chain, which holds the hash of the output that the stage really built, and compares the hashes of each check above. A stage with no realisation is a failure that names the stage, never an equality. The test that breaks it: one changed byte in the output of one stage makes the check fail, with the name of that stage and the first different byte.
- **The check comes with the first recipe of the chain.** Before the seed is a recipe, no stage has a realisation to read, and a check over stages that do not exist proves nothing. So the check is built with the recipe of the seed, and each later stage adds its comparisons to it. Until then, the checks that run compare real bytes: the fixed point of `chibicc` (`modustool c-self-host`), the fixed point of the tool (`modustool self-host`) and the reference runs (below).

### The guest chain: a reference on the host, then nothing

The guest chain is no longer a tier. Its stages 6 to 8 (gcc, LLVM, the Odin fork in the guest builder) are dropped: they are route (A) in a guest, a run of many hours for the trust root that this decision refuses.

Its stages 3 to 5 stay as the reference runs on the host: upstream stage0-posix from its `hex0-seed`, Mes and TinyCC, run by the tool on Linux, with the hashes of `amd64.answers`. They cost nothing new, since they exist. Their value is the texts that each native stage must give again, which a planted kernel of modus cannot change on the host. When each native stage passes its comparison and its fixed point, the reference run of that stage goes, with its pin in `flake.nix`. Its stages 1 and 2, a `hex0` and a `catm` of our own as Linux ELF files, are gone: they were a chain of our own from a seed ("The refused forms"), and the upstream run of stage 3 starts from the `hex0-seed` of stage0 and covers them. The `Guest_Build_Spec` records of the stages are gone too: a recipe in a guest adds the trust of the guest kernel and no check.

The guest builder stays for the recipes of tier 1: a module recipe compiles with the toolchain seed, whose compilers are Linux programs ([lexicon_inputs.md](lexicon_inputs.md)). When the toolchain seed becomes the output of the chain, a module recipe runs the native compiler as a module, and needs no guest.

## The frequent tasks

The desktop builds a process from its private source tree and an explicit catalog hash.
Each retry of evaluation must add an object to the immutable input set. A stalled request ends the build.
The memory object format and the caller's budget constrain each transfer. Check the returned length against the actual allocation.
The offline test changes one log message, builds twice and starts both modules from the same disk name.

### Build an edited module from the desktop

A fresh desktop can use the catalog tree of its image by its exact hash.
The test writes a declaration and Formula source through the console.
It builds the default recipe, delivers the module under a separate disk
name and starts that name with the returned hash. A second edit must
produce a different module and run the changed code. The host supplies
no compiled copy of either test module.

| Task | Expression |
|---|---|
| Check that the tool builds itself to the same bytes | `recipes.build(modus.tool_self_check)` |
| Build the native compiler from the seed | `recipes.build(catalog.bootstrap.native_compiler, substitution = { mode = .Build_Only })` |
| Compare the image of the host with the image of the chain | `recipes.build(catalog.bootstrap.image, substitution = { mode = .Verify })` |

## The refused forms

- **A binary compiler as the trusted root.** The trust then rests on bytes that no reader checks. The bootstrap seed is small enough to read.
- **A pinned toolchain binary forever.** The toolchain seed is the end of tier 1, not of the system. A pin of the Odin fork and LLVM proves who published them, not what they do.
- **A guest Linux as the trust root.** The kernel and the initial archive of the guest are millions of lines built by the compilers of the flake, under each stage. The native chain trusts the kernel of modus at its first run only, and then rebuilds it.
- **A layer of Linux or of POSIX in the system to run the chain.** Against "Objective", rule 3, and property 25. Each port changes the input and the output of its stage to the call form.
- **The C++ route to LLVM as the target.** About 5 million lines of foreign code, a C library of the size of musl, and the nondeterminism of LLVM on the trusted path ("The last mile", option A).
- **A chain of our own from the seed to C.** stage0 and Mes exist and are proven; the native chain takes their source and changes only the input and the output of each stage.
- **A check that compares labels.** Two lists of names always agree. A check compares the hashes of the outputs that the stages built. A first form of the tool, `self-host --verify-chains`, hashed the names of the stages and a catalog of recipes made of label hashes; it could not fail, and it is deleted.
- **A check of the chain before the chain exists.** A check over a catalog of planned stages reads no output. The check comes with the first recipe of the chain ("The checks").
- **The self-hosting check as the proof of the compiler.** It proves the steps of the tool only.

## Subtle points and hazards

- **The seed of modus is larger than hex0.** A module file has a header and tables ([`docs/MODULE_CONTRACT.md`](../../../docs/MODULE_CONTRACT.md), "1. The module file"). The reader of the seed reads the module format too, and the loader that maps it is trusted at the first run.
- **The runtime of the modules is assembly.** `src/runtime/memory.asm` is assembled by a tool of the flake today. In tier 2, `assemble` and the stage assembler assemble it, so it is written in the assembly of modus.
- **The boot program is a UEFI file, not a module.** The native compiler gives its code; the writer of its PE file is a step of the image recipe, built by the chain, or the boot program stays outside the fixed point of the whole system. Its form is an open question.
- **The licenses of the chain.** stage0, Mes and nyacc are under licenses of the GNU family. The system does not ship them: they are inputs of recipes, fetched by hash, and only their outputs enter a module. The reuse list names a work that the system ships or copies ([infrastructure/reuse_list.md](../infrastructure/reuse_list.md)).
- **The language of `src` is the language of the native compiler.** An upgrade of the Odin fork that adds a construct does not change the language of `src`: the native compiler gets the construct first, then `src` uses it.
- **Unpatched TinyCC in the reference run uses the `x86` backend of `mescc`.** Unpatched GNU Mes `0.28` (`PORTING`) uses its `x86` `mescc` backend to bootstrap `tcc-0.9.26-1147-gee75a10c`, because its `x86_64` `mescc` backend does not lower the 42-byte struct initializer `SValue tmp = vtop[0]` in `x86_64-gen.c`. On AMD64, separate the declaration from the assignment to copy the whole structure.

## Open questions

- **The transition to the AMD64 calling convention.** Which TinyCC generation can first use the standard variadic arguments and floating-point operations?
- **The writer of the PE file of the boot program** in the image recipe.
- **Where the native chain runs in the checks**: in the machine test part `bootstrap` of each full check, or in the release workflow only, decided by the measure of its time.

## Historical results of the earlier chain

Built: the seed `hex0` (`src/bootstrap/hex0/hex0.hex0` with `src/bootstrap/hex0/module.lex`, `target = .Hex0`), 619 bytes (141 bytes of code, BLAKE3 `651d5b42915284b289fb7ffd3793efcb59d482c8d598293d46e081745de0e21b`), a module of each boot image that checks itself on its own source on the host; the single-RX-segment native stages `hex1` (`src/bootstrap/hex1/hex1.hex0`, 1,042 bytes, 390 bytes of code, BLAKE3 `3055a019ffb1bbf53e8d445cf220403e4c31d7b98e26b06bb816fb021479aff1`, built by `hex0`), `hex2` (`src/bootstrap/hex2/hex2.hex1`, 1,617 bytes, 965 bytes of code, BLAKE3 `859b49b887c232adea345f45f0933f8ebce9284fb832c6f37d388d5d868491f2`, built by `hex1`), and `M0` (`src/bootstrap/M0/M0.hex2`, 2,424 bytes, 1,771 bytes of code, BLAKE3 `70ad7b01da6db0150fa9b587630f09ac0193170de57fe90f942765b521fe1f5c`, built by `hex2` over `src/bootstrap/hex2/module-amd64.hex2`). `hex1` and `hex2` each reproduce themselves to the same bytes, and the native chain matches upstream stage0-posix 1.9.1 byte for byte through `hex1_AMD64` (622 bytes, BLAKE3 `580b8b771a6dc2b91feb34775ea7152623cc096b37013382f166f2fa9c6d1e40`), `hex2_AMD64`, `catm_AMD64`, `M0_AMD64` (1,684 bytes, BLAKE3 `080eca455a46f2cab998f0ff78b401077294ad612d829397309df7be23fa5a8e`), `M0(cc_amd64.M1)` -> `cc_amd64.hex2` (59,252 bytes, BLAKE3 `3edec77416d339b927eadb29c27a85e29d38a12271b788ea4fa115bd7876b1cd`), and `hex2(ELF-amd64.hex2 + cc_amd64.hex2)` -> `cc_amd64` (17,309 bytes, BLAKE3 `e91376dee1ac7aa4ef6dc5b86c3e73f08b71fc78b5e069f5e80035955eb971e4`). The realisation-based chain checker (`plans_recipes.bootstrap_chain_check`) reads each stage's realisation and stored output bytes, verifies BLAKE3 digests and fixed points, and fails naming the stage and exact first differing byte on any missing realisation or one-byte change. The stage builder of `recipes` lends a fresh zeroed `work` buffer beside `source` and `output`, and the machine test part `bootstrap_chain` runs `hex0 -> hex1 -> hex2 -> M0 -> cc_amd64.hex2 -> cc_amd64` live on modus in call hosts with no grant and no clock, verifying fixed points, upstream hashes, `.Cache_Only` substitution of all 6 native stages without rebuilding, error-record refusals, and the 10-stage realisation check (including fault injection).

Built: the bootstrap lexicon (`src/bootstrap/lexicon.lex`, `src/bootstrap/pins.lex`, `src/bootstrap/chain_verify.c`) declares the content-addressed 7-stage chain (`hex0`, `hex1`, `hex2`, `m0`, `chibicc`, `formula`, `modus`) over `modus.catalog` and `here()`, and builds the cached freestanding C verification module `chain_verify.c` (`stage_count`, `hex0_pair`). In `bootstrap_chain`, two additional live QEMU machines verify Lex evaluation and QUIC object cache substitution: a builder machine builds via `recipes.build_lexicon("build_only")` (`outcome: built`, `origin: local_build`), executes `bootstrap_verify`, and publishes the signed realisation over QUIC (`recipes.publish`); a consumer machine on a separate empty data disk substitutes the output via `recipes.build_lexicon("cache_only")` and `recipes.build_lexicon("prefer_cache")` (`outcome: cached`, `origin: remote_cache`) and executes `bootstrap_verify` without rebuilding.

Built: `modustool self-host`, the fixed point of the tool. `modustool c-self-host`, its host test and the machine test part `bootstrap`: `chibicc` built by clang builds stage 1 through the assembler of modus, stage 1 builds stage 2 with the same hash (359,612 bytes, BLAKE3 `c7b294caf451391a9374c77821055cc4bdc3772f348d013cc19da5cd120f8fc0`), live on modus too; the same `chibicc` compiles Lua 5.4.7, zstd 1.5.7 and SQLite 3.54.1 into modules that pass their tests ([c_compiler.md](c_compiler.md), "State"). The module `c_builder` and its recipes of several units.

Built: the `chibicc -> Formula -> modus` determinism proof (`tools/modustool/commands/bootstrap.fm`, `bootstrap_formula_chain_test.odin`). Self-hosted Stage 1 `chibicc.modus` compiles all 56 C and header files of `FORMULA_SOURCE/src/formula.c` into 18,071,076 bytes of modus assembly text matching clang-built Stage 0 `chibicc.modus` byte for byte (BLAKE3 `335d0ac8c1d51862228304d7400fef20882c7006b67fab5ea34a081cbdc28134`, refusing syntax errors with a diagnostic naming `formula/formula.c`). `chibicc`-built Formula (`build/chibicc/formula`) compiles modus's `math.module` (12,761 bytes, BLAKE3 `1ff4ceacbe8a8ffe22e40fab13698a3b240e307345dec967d005024a1344054b`), `entropy.module` (106,792 bytes, BLAKE3 `ba579faae3db3d4e4316def6baa412e608f01395f5555d394548c3ea09e6dd29`), `store_library.module` (8,329 bytes, BLAKE3 `f6e0f511d5dca2352e7196daa9cb273f7cbf9e85a002b9e0126fe2af7b7f1cce`), `kernel.module` (`--no-simd`, passing `kernel_has_no_vector_instruction` and `module.validate`, 4,686,654 bytes, BLAKE3 `876794769a6a60c8d76d2bf0e944879806cc083262c27af5d80b7c0c06f9845f`), and `BOOTX64.EFI` (5,392,384 bytes, BLAKE3 `9bbe09d202289797c798aa527fa207090fc4ee8b08a804741df23c58ecc370f7`) to the exact same bytes as `clang`-built Formula.

Built, and to go stage by stage: the reference runs on the host (`tools/modustool/commands/bootstrap.fm`, run by the host tests of that package in a shell of the flake). They run upstream stage0-posix `Release_1.9.1` from the 229-byte `hex0-seed` to M2-Planet with the hashes of `amd64.answers` and a fixed point of M2-Planet; GNU Mes 0.28 with nyacc 1.00.2-lb1; and TinyCC `0.9.26-1147-gee75a10c` to `tcc-boot5 == tcc-boot6`. Each archive is pinned by SHA-256 in `flake.nix`. The full fixed point of TinyCC runs only with `MODUS_REFERENCE_STAGE5_FULL=1`.

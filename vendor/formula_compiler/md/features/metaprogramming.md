# Compile-time execution and the build program

## Purpose

A formula program runs formula code during its own compile: to compute a table, to generate code from a description, and to drive the build itself. The build program is a formula program: no second language describes a build. During the compile, the build program receives the messages of the compiler (a declaration was typechecked, a procedure was generated, a phase is complete), inspects them, and adds code. This is the form of Jai.

## Constraints

- **The output is a function of the inputs, byte for byte.** modus names each module by its hash, and its build is reproducible (property 11 of modus). Compile-time code is a part of the compiler: it must not read a clock, a path that the build did not declare, the environment, or the schedule of the threads.
- **The compiler is a stage of the bootstrap of modus.** Compile-time code runs in the compiler, on a Linux host and as a module of modus. So it runs in an interpreter of the compiler, not as code of the host.
- **No cost when unused.** A compile with no `#run` and no build messages does not start the interpreter and does not stop at the barriers of the phases.

## The three forms

### `#run`: execute any code

`#run expression` runs the expression at compile time and puts its value in the program as a constant.

```
crc_table_make :: proc() -> [256]u32 {
	table: [256]u32
	for i in 0..<256 {
		c := u32(i)
		for _ in 0..<8 do c = (c >> 1) ~ (0xEDB88320 & -(c & 1))
		table[i] = c
	}
	return table
}

CRC_TABLE :: #run crc_table_make() // 1 KiB of constant data
```

- **Any procedure** can run: with loops, pointers, records, arenas and the base library. The restrictions are on its inputs ("Determinism", below), not on its code.
- **The value** is any type with no pointer, or a slice or a pointer to memory that the run allocated: the compiler copies that memory into the read-only data of the program.
- **The order.** A `#run` needs the typecheck of the procedures that it calls, and their IR. The compiler typechecks and lowers them first, on demand ([../infrastructure/compiler_architecture.md](../infrastructure/compiler_architecture.md), "Typecheck").

### `#insert`: generate code

`#insert` takes a compile-time string or a `Code` value and puts its declarations or statements at its place.

```
Fields :: [?]string{"x", "y", "z", "w"}

Vector4 :: struct {
	#insert #run fields_text(Fields, "f32") // "x: f32, y: f32, z: f32, w: f32,"
}

swap_all :: proc(a, b: ^Vector4) {
	#insert #run for_each_field(Fields, #code { a.$F, b.$F = b.$F, a.$F })
}
```

- **`#code { ... }`** gives a `Code` value: the parsed tree of the block, before the typecheck. A procedure takes it apart and builds a new one with the procedures of the source module `compiler`.
- **A string** is parsed at its place, as if it was written there. The compiler writes it to a generated file, and a fault in it names a line of that file ("The place of generated code", below).
- **No macro of the text of the source.** `#insert` works on whole declarations, statements and fields, never on a part of a token.

### The build program and its messages

The build program is the `#run` of a procedure that creates a workspace, gives its options and inputs, and reads its messages.

```
#module build

#import "base:compiler"

#run build()

build :: proc() {
	// One workspace for the whole system: a shared source module is typechecked once.
	w := compiler.workspace_create("modus")
	options := compiler.options_default()
	options.target_features = {.AVX2}
	compiler.options_set(w, options)
	compiler.collection_set(w, "modus", compiler.input_folder("src/library/sys/modus"))
	compiler.intercept(w, {.Typechecked, .Phase, .Output})

	// Each output names its root source module; it gets what its root reaches.
	compiler.output_add(w, "kernel", .Modus_Module, compiler.input_folder("src/kernel"))
	compiler.output_add(w, "console", .Modus_Module, compiler.input_folder("src/modules/system/console"))

	exports: Export_Table
	for message in compiler.messages(w) {
		switch m in message {
		case compiler.Typechecked:
			// One message holds a wave of declarations, in a stable order.
			for declaration in m.declarations {
				if declaration.kind == .Procedure && .Export in declaration.attributes {
					export_add(&exports, declaration) // the description, from the types
				}
			}
		case compiler.Phase:
			if m.phase == .Typechecked_All && !exports.written {
				// New code: parsed and typechecked in the next wave.
				compiler.text_add(w, exports_source(&exports))
				exports.written = true
			}
		case compiler.Output:
			// One message for each output, in the order of output_add.
			// The writer of modus makes the file: one writer of the format.
			module_file_write(m, &exports, compiler.output_place(w, m.name))
		}
	}
}
```

## The messages

| Message | When | What the build program reads |
|---|---|---|
| `File` | A file of an input is read | Its name, its hash, its count of lines |
| `Parsed` | A wave of declarations is parsed, in the modification mode only | Each declaration and its `Code` tree, before its typecheck |
| `Typechecked` | A wave of declarations has its types | Each declaration: its name, its source module, its kind, its type, its attributes and notes, its `Code` tree with the types |
| `Generated` | A wave of procedures has its machine code | Each procedure: its size, its count of instructions, its stack frame. Read only |
| `Phase` | A phase ends for the whole workspace | `Parsed_All`, `Typechecked_All`, `Generated_All`, `Written` |
| `Output` | The code of one output is placed | Its name, its segments with their bytes, the symbols, the relocations, the line rows, the types and the variables for the debug information |
| `Error` | A diagnostic | Its place and its text. The build program can count it, not hide it |
| `Complete` | The end | The counts and the time of each phase, for the measures |

- **What the build program can add.** Text or `Code` with `text_add` and `code_add`, before the phase `Generated_All`. A new source module or file with `source_module_add`. In the modification mode, the changes of "The modification mode".
- **What it cannot do in the addition mode** (the default). Change or remove a declaration that exists, or change the body of a procedure. The modification mode allows some changes, in two windows ("The modification mode", below).
- **The filter.** `intercept` names the kinds of messages. A kind that is not named costs nothing: the compiler does not build the message and does not wait.

## The phases and the waves

The compiler works in parallel, so the order in which declarations finish their typecheck changes from one compile to the next. The messages must not show that order. So the compiler delivers them in waves:

1. **A wave** is the set of units that finished a step since the last delivery. At the barrier, the compiler sorts the wave by a stable key: the index of the source module in the order of the inputs, the path of the file in the source module, and the offset of the declaration in the file. Generated text has the key of the message that added it, then the order of the additions.
2. **The build program reads the whole wave**, in that order, while the compiler waits. Code that it adds goes to the next wave.
3. **`Typechecked_All`** comes when no unit is left. If the build program adds code during it, the compiler typechecks that code and sends `Typechecked_All` again. A workspace that adds code at each of 16 rounds of `Typechecked_All` stops with an error: the bound is an option.
4. **The layout of `Context` is closed** at the first `Typechecked_All` ([context.md](context.md), "Refused forms").

The cost of a barrier is the wait of the threads for the slowest unit of the wave. The compiler makes a wave at the end of each phase, and inside a phase only when the build program intercepts the messages of that step.

## The place of generated code

Each line that the compiler compiles has a place that a reader can open: a debugger shows it, and a fault names it. The rule depends on the origin of the code:

| Origin | Place |
|---|---|
| A `Code` value (`#code { ... }`) | The place of each node in the source where the `#code` block is written. No file is written |
| A string (`#insert` of a string, `text_add`, a body that the modification mode builds from a string) | A generated file, which the compiler always writes |

- **The generated file** is `generated/<path of the origin file>.<line>.<column>.<hash>.fm` in the output folder. The origin is the place of the `#insert` or of the call in the build program. The hash is the first 16 hexadecimal digits of the BLAKE3 hash of the text.
- **Line 1 of the file names its origin**: `// #insert, from src/kernel/main.fm:42:2`. The text starts on line 2.
- **The name holds no counter.** Two units can make strings at one place in parallel (a `#insert` in a polymorphic procedure, once for each instance). A counter takes the order of completion; the hash of the text does not. Two equal texts are one file.
- **The file is an output.** The build record names it with its hash, as each other output.

Jai does the same: it writes each string to `.build/.added_strings_w<N>.jai` with its origin in a comment, and a `Code` value keeps the places of its source.

## The modification mode

The build program has two modes, which the workspace option `declarations` selects:

| Mode | Option | What the build program can do |
|---|---|---|
| Addition | `.Add` (the default) | Add text, `Code` and source modules |
| Modification | `.Modify` | The same, and modify a declaration in its two windows |

The modification mode exists for instrumentation and for rewrites over a whole program: count the calls of each procedure, add a check at the entry of each export, replace a procedure body with a generated one. Jai allows the same.

### What changes, and when

A declaration has two windows of modification. Outside them, the compiler refuses a modification, with the place of the call in the build program and the place of the declaration.

| Window | Message | What the build program can modify |
|---|---|---|
| Before its typecheck | `Parsed`: a wave of declarations that are parsed and not typechecked yet. The compiler sends it in the modification mode only | Everything: the type, the fields of a record, the value of a constant, the body, the attributes. It can also remove the declaration. No other declaration was checked against it yet |
| After its typecheck | `Typechecked`, in the wave that holds the declaration | The body of a procedure, and the attributes that change the code only (`#force_inline`, `#no_bounds_check`, `@(cold)`). Never its type: the callers were checked against it |

- **The procedures:** `declaration_replace(w, declaration, code)` and `declaration_remove(w, declaration)` in the window `Parsed`; `body_replace(w, procedure, code)` and `attributes_set(w, declaration, attributes)` in both windows.
- **The old body is a value.** The `Code` tree of the declaration is in its message, so the build program wraps it and does not write it again.
- **A new body is typechecked again**, against the type that the declaration keeps. A fault in it names its place by the rule of "The place of generated code".
- **Two modifications of one declaration in one wave** apply in the order of the calls. The build program runs on one thread, so that order is fixed.

### Why the windows are fixed

A modification is deterministic only if no other unit used the old form before it. The parallel typecheck does not give that guarantee alone:

- **The type of a declaration** is read by each user as soon as it is ready. So the type changes only before the typecheck of the declaration starts: the window `Parsed`, with the typecheck of the wave waiting for the build program.
- **The body of a procedure** is read by `#run` (which executes it), and later by inlining and by the analysis of the context. In the modification mode, `#run` does not execute a procedure until the wave of its `Typechecked` message is closed. Inlining and the analysis of the context start after `Typechecked_All`. So in its own `Typechecked` wave, no unit has used the body yet, at any schedule.
- **A later window is refused.** At a later wave, a `#run` can have executed the old body or not, depending on the schedule. A modification there makes the output depend on the schedule.

### How a reader sees a modification

- **The build record** holds one entry for each modification: the declaration (source module, file, offset, name), the window, the kind (replace, remove, body, attributes), the BLAKE3 hash of the canonical encoding of its `Code` tree before and after, and the place of the call in the build program. A recipe of modus keeps the build record with the outputs.
- **The code that runs has a place.** A body built from a `Code` value points to the source of the build program; a body built from a string points to its generated file ("The place of generated code"). So a debugger shows the code that runs, not the replaced body.
- **The log** has one line for each modified declaration, with its name and the place of the call.

### The cost

- **The addition mode pays nothing** for this mode.
- **The modification mode** adds one barrier for each wave of `Parsed` messages, and `#run` waits for the close of the `Typechecked` wave of each procedure that it executes. The time of each wait is in the message `Complete`.

### The test that breaks it

A workspace in the modification mode holds `f :: proc() -> int { return 1 }` and `K :: #run f()`. The build program replaces the body of `f` with `return 2` in its `Typechecked` wave, and records a second replacement of `f` at `Typechecked_All`. Compile it with 1 thread, 16 threads, and `--schedule-seed=N` for 100 seeds. Each compile must give `K = 2`, refuse the second replacement with the same text, and write the same build record, log and outputs.

## Determinism and `--impure`

Pure `#run` is the default. What pure compile-time code can read:

- **The files of the inputs.** The build program names each input with `input_file` or `input_folder`. The compiler records the path and the BLAKE3 hash of each file it reads. A recipe of modus gives the inputs by hash, so the record of the compile names exactly what it read. `#load("name")` reads a path from the folder of its file, `..` allowed, as in Odin (decided by the owner on 2026-12-02, so the translated code of modus reads its resources unchanged); its value is a constant string, and a variable with no type that it starts has the type `[]u8`, as in Odin (`kernel_file := #load(...)` of the boot program of modus); the record of each file that it reads, with its hash, comes with the cache of modules.
- **The options, the source and the messages.**
- **Its own memory.** Each run has an arena of the interpreter. A pointer of compile-time code is an offset in that memory: it never shows an address of the host.

What pure compile-time code cannot read: a clock, the environment, a path of the host that is not an input, the network, a foreign procedure, a raw system call, a random source (a seed in the options gives a generator of the base library), the count of threads, the order of the work. Attempting a foreign call or raw `syscall` without `--impure` stops the compile with a diagnostic stating `--impure` is required.

### Opt-in `--impure` build programs

Passing `--impure` (for example `formula build --impure examples/visualiser`) opts out of the pure sandbox for interactive host tooling such as a live compilation visualiser (`src/commands/build.fm`, "Build-script mode"):

- **A build program becomes a program of the host.** When the root module has top-level `#run` statements and no `main`, the compiler writes an entry that runs those statements in their order, builds an executable for the host with it, runs that executable, deletes it, and exits with its code. The statements do not run in the interpreter then (`run_top_level_runs_in_list`), so they can call foreign procedures and make system calls.
- **Host OS identification.** `compiler.HOST_OS` is `Host_Os.Unknown` in pure mode (preserving byte-for-byte host independence) and `.Linux` or `.Windows` under `--impure`.
- **Modus recipes never pass `--impure`.** Pure reproducible builds remain the uncompromised default.
- **Not built:** a native `#run` in the compiler process (machine code mapped writable, then executable, with the procedures of `base:compiler` bound to the live compiler). Until 2026-12-11 this section described it as built; `src/` has no such code. The interpreter of the IR ([../infrastructure/one_ir.md](../infrastructure/one_ir.md), "Step 5") runs the same IR that such a mode would compile.

What it can write: only the outputs that `output_place` names, in the folder of the outputs, and the messages of the log. A recipe of modus takes the outputs as a tree.

The test that breaks the design on its first day: compile the same workspace with 1 thread, with 16 threads, and with 16 threads and the option `--schedule-seed=N`, which shuffles the order of the work queue with a seed. The outputs and the log of the build program must be the same bytes for each N.

## The interpreter

- **It runs the SSA IR of the compiler** ([../infrastructure/compiler_architecture.md](../infrastructure/compiler_architecture.md), "The IR"), after the same front end and the same lowering as the machine code. So a procedure has one meaning: there is no second front end for compile-time code.
- **Its memory model is the target:** x86-64, 64-bit addresses, little-endian, the layout of the types of the target. Its float operations are the operations of SSE, on the host processor, which gives the same bits.
- **A load or a store through a pointer reads the place as bytes of the layout when the place holds a value of another type**: a byte of a buffer, a field. `unaligned_*`, `volatile_*`, `atomic_*` and `read`/`write` take this one path (`ct_pointer_load`, `ct_pointer_store`). A place of the type of the pointer keeps its value whole, with the addresses that it holds. A union is its variant, then the tag of its layout. Until 2026-12-10 `volatile_*` and `atomic_*` took the cell as a value of the type of the pointer, so through bytes they read and wrote one byte, and a union went to bytes as nil.
- **`transmute` between two types of one size where one is no scalar reads the bytes of the layout of the value as the target**, as the code does: a union and bytes, a record and an array or an integer, bytes and an integer (`ct_eval_expr_transmute`). Between two scalars it converts the value. Until 2026-12-10 a pair that the interpreter did not know kept the value of the source, so `transmute(u32)[4]u8{...}` gave 0 (`tests/run_transmute_shapes.fm`).
- **An untyped integer holds 128 bits.** A value of the type `untyped int` keeps the high half of its two's complement in `int_hi`, also when the value fits in 64 bits: 0xFFFFFFFFFFFFFFFF is the low half all ones and the high half zero, -1 is both halves all ones. So an operator between two untyped integers, and a unary operator on one, works on 128 signed bits, and the conversion to a type reads the two halves. A typed integer of 64 bits or less keeps its value in `int_val` alone; an operator between an untyped integer and such a value works on the 64 bits of that type. Until 2026-12-10 an untyped integer that fit in 64 bits kept only `int_val`, so 0xFFFFFFFFFFFFFFFF and -1 had one form: where no type was expected, `0xFFFFFFFFFFFFFFFF * value` of a `u128` multiplied by 2^128 - 1 (`tests/run_untyped_wide.fm`, found by `formulatool fuzz`).
- **A loop over a place reads it at each step.** `for element in array`, where `array` is a variable, a field or an element of one, or a dereference, reads the element of each step from the place, as native code does, and gives the loop variable a copy of it: a write of the body to a later element shows when the loop reaches it. Another iterable, a constant or the result of a call, is evaluated once. Until 2026-12-10 `#run` evaluated the array as a value, a copy, before the loop (`tests/run_for_in_place.fm`, found by `formulatool fuzz`).
- **An address goes through bytes in the interpreter of the IR**, as in the code: a string, a slice, a pointer and a record that holds one, stored into bytes and read back, keep their addresses, and `transmute` and `mem_copy` read the bytes of the target (`tests/run_address_in_bytes.fm`). Each `#run` that calls a procedure runs on the interpreter of the IR first (step 5 of [../infrastructure/one_ir.md](../infrastructure/one_ir.md)). The interpreter of the AST, which runs the others until step 5 ends, holds such a value as a cell of its own: a store of it into bytes, and a read of one from bytes that are not zero, is an error there, `` `#run` cannot keep the address of `name` in bytes `` (`ct_address_check`), decided on 2026-12-10 by the owner, when the address was lost with no error.
- **Each access is checked** against the arena of the run. A fault stops the compile with the stack of the compile-time procedures and their places in the source.
- **`mem_copy`, `mem_set` and `mem_compare`** run as native code of the compiler: the main cost of a writer of files is a copy of bytes.
- **Budget.** A run has a bound of instructions (an option). An endless loop stops the compile with its place.
- **Its frames are on the stack, with a fixed limit** (decided by the owner on 2026-12-10, after the review of the loop of activations). A call of compile-time code recurses in the interpreter of the AST, and a recursion stops with an error at 151 nested calls (`CT_MAX_DEPTH`): "#run recursion reached 151 nested calls in `name`". The limit is a count, the same in each build, on each thread and for each count of threads. Reason for 151: it follows from the frames. A level of a recursion in a `return` holds a call, a block, a `return` and two expressions, 13 KiB of native frames of the interpreter (`CT_LEVEL_KIBIBYTES`, from `CT_FRAME_*`), and 151 levels fit in the 2 MiB budget beside the frame of the body of the deepest call (68 KiB) and the frames of the `#run` around the first call. The step `interpreter_frames` of `formulatool test` reads the frames from the prologues of the procedures in the built compilers, debug and `--release`, and fails when a `CT_FRAME_*` differs, so a frame that grows lowers the limit instead of passing the budget. A call keeps its arguments in an arena of its thread, not in its frame: with its arrays in the frame, a level counted 36 KiB and the limit was 48. The deepest `#run` code of the tests, in `std:json`, nests 20 to 23 calls. The interpreter counts these frames for each nest of `#run` code (`ct_nest`, `CT_NATIVE_BUDGET`, 2 MiB): a nest of calls in arguments or of expressions that passes it stops with an error, never with a signal. The interpreter of the IR (step 5 of [../infrastructure/one_ir.md](../infrastructure/one_ir.md)) keeps its frames in a list and removes the limit.
  - **The kinds of statements and expressions that take many locals have procedures of their own** (`ct_eval_stmt_assign`, `ct_eval_expr_slice`, ...), and the body of a call (`ct_eval_call_expr_body`, 72 KiB) is off the stack during the call that it asks for. A byte view, `mem_copy` and `mem_zero` use a buffer of the thread (`Program.ct_scratch`, `ct_step_bytes`), not one in each frame. Names, indexes, binary operators and declarations of variables stay in the dispatchers: they are most of the steps, and a call for each costs more than their frames save. Without these changes a level held about 150 KiB, so fewer than 16 levels fit.
  - Refused: the loop of activations of 2026-12-10, which ran each call past the 16th from a list and ran the statement of a call again from its start, with the values of its calls. It recorded the calls only, so a read after a call saw what the callee changed (`y = x + bump(&x)`), and a value recorded by the order of the calls could feed the other branch of `&&` or `? :`: the value of a `#run` depended on whether a call was deeper than 16 (`tests/deep_run.fm`). Refused: a larger stack, and a stack that grows in segments: each only moves the limit ([../infrastructure/compiler_architecture.md](../infrastructure/compiler_architecture.md), "The job system").

## The state of the compiler

- **`#run` works on one thread, during the typecheck.** A `#run` that calls a procedure checks the body of that procedure at once, then lowers it. The waves and the build program come next.
- **A polymorphic procedure runs its checked instance in `#run`.** Only the checker unrolls `#for` and runs `#modify`, so the interpreter runs the instance that compiled code runs. Before a `#run` expression runs, the checker checks each of its calls that names a polymorphic procedure, as callee or as argument, as a body checks a call (`ct_check_polymorphic_calls`): this makes the instance. In a body, that check sees the local constants and adds no call to the procedure. A procedure that the expression calls is checked before it runs, so its own calls hold instances. A call in a generic body that the interpreter runs holds none, so the interpreter takes the instance from the cache of the checker by the bindings of the call (`ct_checked_poly_instance`); a procedure with `#modify` runs its instance only when the call holds it, as the clause rewrites the key of the cache. If no instance exists, the generic body runs, except when it holds a `#for`: then the `#run` fails at its place, with the name of the procedure. *Refused:* a second unrolling of `#for` in the interpreter, which would have to give the same nodes and facts as the checker. *Refused:* run a generic body with its `#for` skipped, which gave a wrong value with no error.
- **`#insert` of a string works at the level of the file and in a body.** At the level of the file, the inserts run after the collection of the declarations, in the order of the files. Their declarations join the source module, and a generated file can insert again. In a body, the statements share the scope and the defers of the insert. Each check of the body parses the text again, so each instance of a polymorphic procedure has its own nodes. Generated code sees the imports of the file of its insert, and imports nothing itself. `#insert` inside a record comes later.
- **`#insert` of a `Code` parses the tokens of its block again** at each insert, as new nodes with the places of the source: a fault names the line of the `#code` block, and two inserts, or two instances of a polymorphic procedure, have their own nodes. `Code` is `distinct u32` in the prelude; its value is the node of the block, a value of the compile only. The procedures that take a `Code` apart and build one (`compiler.code_*`) come with the build program.
- **`base:compiler` has its first procedures**, which the interpreter runs and the code of a program refuses (a trap): `workspace_create`, `workspace_compile(w, root)`, `output_image`, `output_rebases`, `procedure_place`, `output_rodata_start`, `output_data_start`, `output_context_place`, `bytes_new` and `output_write(name, bytes, executable)`. A workspace is a whole compile of its own, inside the run, with no messages yet: the waves come with the parallel compiler. `output_write` writes only inside the folder of `--out` of `formula build` (`build/out` with no `--out`), and a name with `..` is refused. A command with no output folder (`formula check`, the language provider, `formula measure`, `formula ir`) runs the build program as a build does, so it gives the same errors, but `output_write` writes nothing and returns true.
- **The declarations before the waves.** Until the parallel compiler sends messages in waves, a build program reads the declarations of a workspace in two steps. `workspace_check(w, root)` typechecks the root and its imports and makes no code. `declaration_count`, `declaration_name`, `declaration_kind` (a `compiler.Declaration_Kind`: `.Constant`, `.Variable`, `.Procedure`, `.Type`), `declaration_type` (the type, printed) and `declaration_attribute(w, i, name)` read the declarations of the root source module, in the order of the source. `code_add(w, text)` adds text to the root source module, and `workspace_compile` compiles the root with all of the added text. Each compile starts from the sources again, so the result is a function of the root and of the texts, in their order. This is the round of `Typechecked_All` with one wave.
- **The messages on one thread.** `workspace_begin(w, root)`, then `message_next(w)` until `.Complete`: a `compiler.Message`, `.Typechecked` (`message_declaration` gives the declaration for the `declaration_*` procedures), `.Phase` (`message_phase` gives a `compiler.Phase`, `.Typechecked_All` or `.Generated_All`), `.Output`. A workspace is a `compiler.Workspace`. These types are a text of the compiler in `base:compiler`, beside its procedures, so a build program names the members and never a number. The wave of Typechecked is the declarations of the source modules (not the prelude) in the order of the files and of the source, so it is the same at each compile. Text that `code_add` adds before the next message after Typechecked_All starts a new round on the same check, and the next wave holds only the declarations that no earlier wave gave. The 16th round stops the build. `message_checked(w)` gives the count of units (declarations, bodies and directive statements) that the last round checked. The code is made once, after the last round. `workspace_failed` tells whether a check or the code failed. The waves of the parallel compiler keep this order. A workspace checks the declarations with the procedures of a build (`register_declarations`, `prepare_declarations`, `resolve_declarations`, `check_defaults_and_global_values` of `checker/pass4.fm`), so it expands each top-level `#if` block, each `#insert` declaration and each `#if` block that waits for `#run`, as a build does (`tests/workspace_expansions.fm`); before 2026-12-09 it had a copy of these steps without the last two, and a program that declared a procedure in them failed in a workspace.
- **A missing name waits.** In a workspace that gives messages, a name that no scope has makes its unit wait on it instead of a diagnostic: a declaration of a file, a body, or a directive statement ([../infrastructure/units.md](../infrastructure/units.md)). A unit that reads a waiting declaration, or runs a procedure whose body waits, waits on it. A declaration whose text holds a wait (from its first token to the next declaration of its file) gets its Typechecked message in the round where its units check with no wait. If the build program adds code at Typechecked_All, the next round parses it into the same source, declares its names, and checks its units and the units whose waits it satisfies: no other unit checks again. If it adds nothing, the waiting units check again with no waits, so their missing names give the diagnostics of a plain compile, with their suggestions, and the workspace fails. `examples/commands` is one loop over one workspace: `main` names `COMMANDS` and `run_command`, which the build program writes from the `@(command)` procedures that the messages give.
- **The wait is a unit that checks again from its start, not a suspended unit.** A unit that waits keeps nothing: its diagnostics go nowhere, and when it checks again its node facts are written again, its entities and constants of the first check are abandoned, a record declaration keeps its type, and a procedure literal takes back its procedure. The rounds run on one thread in the order of the units, so the result stays a function of the root and of the added texts. A checker that suspends a unit in place is layer 4 of [../infrastructure/units.md](../infrastructure/units.md).
- **Parallel waves, declared inputs by BLAKE3 hash, and `--schedule-seed`.** `workspace_begin` / `message_next` runs speculative parallel body waves across worker threads (`sub.thread_count`) and defers waiting units cleanly to deterministic serial checking while delivering declarations in canonical file/source order. `compiler.input_file` and `compiler.input_folder` restrict pure workspace `#load` reads to declared paths; `compiler.input_count`, `compiler.input_path`, and `compiler.input_hash` expose sorted normalized paths and 64-hex BLAKE3 digests of all source and `#load` files read by the workspace. `--cache` manifests (`V2`) track `#load` files (`L` entries) and invalidate automatically on resource edits. `--schedule-seed=<N>` shuffles parallel worker queues deterministically to verify byte-identical outputs across schedules.
- **The system of a workspace.** `compiler.workspace_set_system(w, .Freestanding)`, before `workspace_begin` or `workspace_compile`, compiles the workspace for that system (a `compiler.Workspace_System`: `.Linux`, `.Windows`, `.Modus` or `.Freestanding`): its `target.OS`, and its `TARGET_OS` for `#config`. With none, a workspace compiles for the system of its build program. `compiler.workspace_system(w)` gives it to a writer. Reason: the build program knows what it writes. An EFI application that a build program of Linux compiled with no system got the handler of the system of Linux ([context.md](context.md), "The handler of the system"), which calls `write` of Linux in the firmware. Before 2026-12-11 a build program could not say it: `examples/modus_boot` gave `--define TARGET_OS=Freestanding` to the command, which set the system of the build program and of each of its workspaces.
- **A build program reports an error with `compiler.error(place, message, help)`**: an error of the compile at `place`, a `Source_Place` that a writer takes with `#caller_location`, in the form of [diagnostics.md](diagnostics.md), with `help` as its `help:` note (none when it is empty). The run stops there, so the `assert` around the writer gives no second error. It returns `false`, so a writer writes `return compiler.error(...)`. Before, a writer returned `false` with no reason, and the build program stopped on its `assert`. A `Source_Place` of the call of a writer comes from its parameter `place := #caller_location`: in a run, as in compiled code, it is the place of the call. Before 2026-12-11 the interpreter evaluated `#caller_location` where the parameter declares it, so a writer named its own declaration. The head of the error moves from the `(` of the call to the start of its callee, as a diagnostic places its head.
- **A workspace of rounds checks the defaults of the context** in its first round, as pass 3.5 of `check_program` does (`check_context_default_values`), because the start of its program lowers them. Before 2026-12-11 a workspace of `workspace_begin` never checked them, so a start that wrote a default refused `main`. The default of `assertion_failed` of the system, which each workspace of Linux holds, showed it in the mode of modification of the step `cli`.
- **Modification mode (`Parsed` and `Typechecked` windows).** `compiler.workspace_set_mode(w, .Modify)` enables `Message.Parsed` (`Phase.Parsed_All`) and `Message.Typechecked` modification windows via `declaration_remove`, `declaration_replace`, `body_replace`, `declaration_body_source`, `modification_count`, `modification_record` (with before/after BLAKE3 hashes), and `modification_refusal`. In `.Modify` mode, `#run` waits until any called procedure's `Typechecked` wave closes so compile-time evaluation always sees replaced bodies regardless of thread count or `--schedule-seed`.
- **The generated file is not written yet**, because the compiler has no output folder yet. Its path names the place and the hash of the text, and a diagnostic names it. The hash is FNV-1a on 64 bits until the compiler has BLAKE3.
- **The addresses of a run are virtual.** The memory of the run is at `1 << 32`, rodata at `2 << 32`, data at `3 << 32`, and procedure `i` at `(4 << 32) + 16 i`. A pointer that data holds is written with its address of the interpreter, and the image replaces it later with its rebase. So the interpreter reads a constant string as the code reads it.
- **A run writes a copy of data.** The variables of the file in the image keep their initial values whatever a run does.
- **The value of a run** is a constant: an integer, a float, a boolean, an enumeration, a string (its bytes are copied), or a record or an array with no pointer (its bytes go to rodata at their first use).
- **A fault stops the compile** at the `#run`, with the reason and the procedure where the run stopped. The IR has no places in the source yet, so the line inside that procedure is not given.
- **Measure** (2026-12-02, host load about 100 on 16 threads): `fib(27)`, about 830,000 calls, takes 0.11 s of user time in the compiler built by clang `-O2`, and 2.2 s in the compiler built by chibicc.

## First-class compile-time scopes and `#expand`

Procedures marked `#expand` expand inline at the call site with full hygiene by default: local names inside the macro never capture bindings in the caller. When a macro needs controlled access to a caller's lexical bindings, it receives a compile-time `Scope` parameter defaulted to `#scope_caller`:

```formula
alpha :: proc(c1 := #scope_caller) #expand {
	value := 19
	beta(c1)
}

beta :: proc(c1: Scope, c2 := #scope_caller) #expand {
	result := c1.value + c2.value // 23 (main) + 19 (alpha)
}
```

- **Composable across arbitrary nesting**: passing `c1: Scope` through `alpha` into `beta` distinguishes `main`'s scope from `alpha`'s scope without fragile one-level backtick escapes.
- **Compile-time-only type**: `Scope` exists only during `#expand`, `#run`, and `#insert` checking. Storing a `Scope` in a runtime struct or returning it from a runtime procedure is a compile error.
- **Exact-scope vs upward lookup**: `c1.name` resolves by walking upward from `c1`; an explicit local-only form (`c1.#local.name`) checks only `c1` itself so a missing caller binding never silently resolves to a module global.
- **Parallel determinism**: `#expand` and `Scope` only read and bind inside the calling procedure body, never mutating external top-level declarations, so parallel unit typechecking stays deterministic.
- **`return` and `or_return` leave the expansion, not the caller.** The checker types the body against the results of the `#expand` procedure, so `return` gives the results of the expansion, and `or_return` gives the failure as its last result (false for a `bool`) with the named results before it; the code of the caller goes on after the call. Each leaves after the defers of the blocks of the body; a `defer` at the top of the body belongs to the block of the caller ([data_oriented_constructs.md](data_oriented_constructs.md), "Caller-scoped `defer` inside `#expand`"). Reason: a hidden return from the caller would make one call of an `#expand` procedure end the procedure that calls it, with a result that the checker never checked against it.

## Refused forms

- **Native execution of compile-time code** (generate x86-64 for it and call it in the process of the compiler). It runs faster, but it gives compile-time code the addresses of the host and the whole memory of the compiler, and it needs executable memory, which a module of modus does not get by default. It is a possible later step if a measure shows that the interpreter takes more than 10% of a build of modus (`ROADMAP.md`, "Maybe").
- **A second language for the build** (a script language, a file of rules, a `Makefile`). The build program is formula, with the types and the tools of the language.
- **Messages in the order of completion.** They give a different log and different generated code at each compile.
- **A modification at any time** (any wave, any part of a declaration). A user of the old form can have run before the modification at one schedule and after it at another. The two windows of "The modification mode" close that hole.
- **A modification that the outputs do not show.** A reader of the source then reads code that does not run. The build record names each one, and the debugger points to the code that runs.
- **A printed copy of each generated or modified declaration.** A `Code` value already has a place in the source of the build program, which the reader has. Only a string has no place, so only a string gets a file.
- **A generated file only on an option.** A fault can occur in a build that ran without the option. The files hold the text of the strings only, so they are small.
- **Ambient file access at compile time.** The record of the compile does not name what was read, so a recipe of modus cannot reproduce it.

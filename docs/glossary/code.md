## Code

### Module

A module is the one format of compiled code in the system: a file of position-independent machine code that exports functions and is named by the hash of its bytes.

A library, a process, a service, a command and the kernel are all modules of one format, where other systems have executables, shared objects and kernel modules. Its identity is the BLAKE3 hash of the whole file, and each import names a module by that hash. Example: `c = load("calendar")` calls `calendar` exports directly under `c.`; `c = isolate("calendar")` starts it in a call host. A module is not a package of a source language: packages of `src/library` compile into modules and have no hash of their own.

The design: `docs/MODULE_CONTRACT.md`, "1. The module file".

Do not use: unit, library, executable, binary, package, DLL, shared object. "Kernel module" names the Linux concept only.

### Export

An export is a function that a module makes callable from outside the module, with a description of its parameters and its result.

An export is the only thing that a module offers: a reader reaches data through a function. Its record in the Functions table of the module metadata gives its name, its code, its parameters, its result and its error record, so a caller needs nothing else. One export serves a direct call through an import slot, an isolated call through a call ring, and a command of the console. Example: `sample.sum_values(readings: Table(Reading, Read)) -> Integer`. An export is not a symbol of an object file: no search by name happens at run time.

The design: `docs/MODULE_CONTRACT.md`, "4. The call form".

Do not use: symbol, entry.

### Import

An import is the name of another module inside a module: its hash, with the exports that the importing module calls.

An import replaces the library search path of other systems. The loader does not search: it finds the module with that hash in its load source, or the load fails with the stage Find. A module with another hash is another module, and only a replacement can put it in the place of the import. Example: the module `agenda` imports `calendar`; `manual.edges()` shows that edge, and `replace("calendar", "calendar_fixed")` makes the loader give `calendar_fixed` in its place.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading".

Do not use: dependency, link.

### Module graph

The module graph is the set of modules as nodes and their imports as edges: one edge goes from the module that imports to the module that it imports.

The module graph answers two questions: which modules a process contains, and which processes a bad module reaches. Only an import by hash is an edge: a source library, a load by name, a connection to a service and a replacement are not edges. The site draws the graph of the build from the files. `manual.edges()` gives the graph of the processes that run, from the module records of the kernel, with the replacements that the loader applied.

The design: `docs/MODULE_CONTRACT.md`, "Replacement of an import".

Do not use: dependency graph, call graph, link map.

### Command

A command is an export that the console can call: it is not a separate kind of thing.

In other systems a command is a program that parses text arguments and writes text. Here the console reads the description of an export, completes its name and its arguments, checks their types, calls the export and shows its typed result. So help, completion and argument checks come from the module metadata, not from code in each module. An export is a command when the console can give each of its parameters. Example: `monitor.processes()` calls the export `processes` of the module `monitor`, and gives a table.

The rule: `docs/PROPERTIES.md`, "19. A command is a function: no text between processes".

Do not use: CLI program, tool, script.

### Module metadata

The module metadata is the description of a module inside its own file: its segments, imports, exports with the type of each parameter and result, origin and documentation.

The module metadata is the one source of facts about a module. The loader reads its loader tables; the console, the manual and the information functions read its description tables. No separate manifest or header file exists, so no copy can disagree with the module. The hash covers the metadata, so a description cannot describe another version of the code. Example: `manual.check` reads the metadata of a module file and gives a problem for each rule that it breaks.

The design: `docs/MODULE_CONTRACT.md`, "1. The module file", and `docs/PROPERTIES.md`, "12. Module metadata in flat tables, read through functions".

Do not use: headers, manifest, symbol table.

### Flat table

A flat table is an array of records of a fixed size at a known offset: the form of the module metadata inside a module.

A flat table needs no parser: a reader takes the offset, the count and the record size from the table directory, and reads a record by its index. Index 0 is the empty record. A record can gain fields at its end, and a reader of another size still reads it. A question across many modules is one linear read of small tables, not a query in a database.

The rules: `docs/PROPERTIES.md`, "12. Module metadata in flat tables, read through functions", and `docs/PROPERTIES.md`, "13. Data-oriented kernel internals".

Do not use: section, blob.

### Format header

A format header is the first 12 bytes of a binary format that crosses time or machines: a magic of 8 bytes that names the format, then its version as a u32.

A file, an object of a store and a message to another machine start with it. One table, `modus:contract/format_header`, holds the unique magic and the version of each format. Each format reads its header at one border, which refuses another magic, another version and a header cut short, and names the found value and the expected value. A structure that lives only in memory between the modules of one boot image has none. Example: a module file starts with the bytes `MODULE`, two zero bytes, then the version 9.

The design: `src/md/data/format_headers.md`.

Do not use: magic header, version header.

### Contract description

The contract description is a file of the module format, with no code and no export, that describes the records, the enums and the constants of the contract packages.

The describe step of the build writes it: the parser names each declaration of a contract package, and the compiler gives each size, offset and value. Its tables are those of the module format, with two more: `Enumerations` and `Constants`. Each language binding is written from it and from the module files of the library modules, never from the Odin source. The SDK holds it. It is planned work.

The design: `src/md/infrastructure/sdk.md`, "The contract description".

Do not use: interface definition, IDL, schema.

### Role contract

A role contract is a file of the module format with no code that describes a role: its exports, its record types, its record outputs and its record inputs, named by the hash of the file.

A module lists the hashes of the role contracts that it fills. The root service gives it the role only when its descriptions pass the check of a replacement against the contract. A new version of a contract is a new hash; a holder can fill two. A client is built against one hash and asks for it when it connects. It is not the contract description, which describes the contract packages for other languages.

The design: `src/md/features/roles_and_contracts.md`.

Do not use: interface definition, protocol (for this), service type.

### Conformance suite

A conformance suite is the set of host cases and machine cases that each holder of a role must pass, written against the role contract and never against one holder.

The tool runs the suite of a role against each module that a default role table or a plan of the tests names, so a role that is replaceable is a test that can fail. The suite checks the facts and the records of the contract only. A test of the look or the lines of one holder is a test of that holder, not of the role.

The design: `src/md/features/roles_and_contracts.md`, "Conformance".

Do not use: compliance test, certification, test kit.

### Language binding

A language binding is the set of files that let a program of another language read and write the records of the contracts and call the exports of the library modules.

The tool writes each one from the contract description and the module files, with one generator. The C language binding, a header for each contract package and for each library module, is the first; Zig and Rust are later targets. Each is a file of the release, signed with it. A check compiles a C program against it and compares each layout with the compiler of the contracts. It is a derived file: the module format stays the source of truth. It is planned work.

The design: `src/md/infrastructure/sdk.md`, "The language bindings".

Do not use: FFI, wrapper, stub, bindings (alone).

### Replacement

A replacement is a record `{hash, hash}` that the starter of a process gives to the loader: where a module imports the first module, the loader loads the second one.

A replacement fixes a module in every process that imports it, with no new build of its importers. Example: module B has a security fault; a replacement `{B, B2}` makes each import of B load B2. The loader compares the description of each export that the importer uses, and one difference refuses the load. A replacement is visible in the module record of B2, and a process cannot ask for one or refuse one. The root service applies it only for a signed replacement row.

The design: `docs/MODULE_CONTRACT.md`, "Replacement of an import" and "Who may replace a module".

Do not use: override, shim, LD_PRELOAD, DLL redirection.

### Replacement row

A replacement row is a record of the replacement list: the hash of a module, the hash of the module that a loader gives in its place, the importer scope, and an Ed25519 signature over those three by the key of a principal.

A replacement row is the consent of a principal to one replacement. The root service writes a replacement in the replacement table only for a row whose signature verifies under the key that it trusts for its scope: for the scope System, the signing key of the system. Example: `replace("calendar", "calendar_fixed")` succeeds because the boot image holds a signed row for that pair; `replace("calendar", "math")` is refused. The row is not a proof that the module is correct: the check of the loader still compares the descriptions.

The design: `docs/MODULE_CONTRACT.md`, "Who may replace a module".

Do not use: replacement certificate, allow list entry.

### Replacement list

The replacement list is the resource `replacement_list` of the boot image: the replacement rows that the tool signed when it wrote the boot image.

The tool signs each row with the key that signs the system description of the volume, so the system description lists the list and a test volume signs it with the test signing key. The format is `src/library/modus/contract/replacement_list`: a header of 16 bytes, then rows of 136 bytes, at most 64. The root service reads it at each `replace` that adds a record, and verifies the row of the pair; it is not the replacement table, which holds the replacements that apply now.

The design: `docs/MODULE_CONTRACT.md`, "Who may replace a module".

Do not use: allow list, whitelist, replacement manifest.

### Replacement table

The replacement table is the list of the replacements of the machine, which the root service holds and gives to the loader of each process that it starts.

A process that loads modules, such as the console or the manual, receives the table with the right Read and reads it before each load. A process cannot change it. A process with the role Replace asks the root service: `replace("calendar", "calendar_fixed")` adds a record, `replace("calendar", "")` removes it, and `replacements()` lists the table. A change applies to the loads that follow; a process that runs keeps its modules. It is not the replacement list, which holds the signed pairs.

The design: `docs/MODULE_CONTRACT.md`, "Replacement of an import".

Do not use: override list, LD_PRELOAD, redirection table.

### Loader

The loader is the code in user space that builds a process or a module space from a module and its imports (`src/library/modus/system/load.fm`).

The kernel loads no module: it maps memory objects and records what the loader asserts. The loader finds each module by hash in its load source, maps its segments, rebases them, binds each import slot, and writes a module record. On a failure the module space stays as it was, and the caller receives a load error. The loader runs in the process that starts another process, such as the root service, or in a process that loads a module for itself. It has no search path.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading", and `docs/ARCHITECTURE.md`, "U3. Module store and loader".

Do not use: linker, dynamic linker.

### Prepared module

A prepared module is the set of memory objects that hold the parts of a module that do not change after the load, kept by the process that starts processes, by the hash of the module.

A prepared module lets many processes share the pages of one module: its code, and the segments that are read-only after the load. The table `system.Prepared_Modules` keeps each handle without the right Write, so a write of a process to its code is a page fault. Each process still receives its own copy of each writable segment. The kernel learns nothing of the module format: it maps memory objects with the rights of their handles.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading".

Do not use: shared library, image cache, page cache.

### Shared code

Shared code is the pages of a prepared module that each process of the module maps without Write: its code, its constants and its data that is read-only after the rebase.

Shared code is why one module in many processes costs its pages once. Each process still has its own copy of each writable segment, made from the bytes of the file. Shared code needs code that the loader never writes: a call to another module goes through an import slot in data, so the code pages stay identical to the file.

A merge of two modules into one makes a new hash, and two processes that merge the same module do not share its pages.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading".

Do not use: text segment, shared object.

### Import slot

An import slot is 8 bytes of data of a module that the loader writes with the address of one export of an import.

A call to another module is one indirect call through an import slot: `call *slot(%rip)`. So the code never changes with the place of the other module, and code pages stay shared. After the bind the loader makes the import slots read-only. An import slot is bound once, at load, with no lazy binding: a missing export fails the load, never a later call. Measured: a call through an import slot costs about 3.5 ns in the process `imports`.

The design: `docs/MODULE_CONTRACT.md`, "3. Static is dynamic".

Do not use: GOT entry, import address, stub, slot (alone).

### Load source

The load source is what a loader can read: the files that its process was granted, each named by its hash, and the replacements that the starter of the process gives.

The load source closes the hole of a global library directory. A loader finds an import only there, and checks the hash and the tables of each file before it uses it; the root service also gives the table of its image entries already checked, so no entry is hashed twice. A call host receives a list of files from the console; a disk process gets the files of its import scan. A file that the load source does not hold gives the load error Find.

The rule: `docs/PROPERTIES.md`, "20. No ambient access: the other holes to close".

Do not use: search path, library path, module store (for this).

### Disk process

A disk process is a process whose module file is an object of the store `module_files` of the storage service, and not a file of the boot image.

A disk process adds a module to a machine with no new boot image. The principal names its file by a nickname and by its hash: `start_from_disk("visitor", "5f0c…")`. The root service starts the bytes only when their BLAKE3 hash is that hash: the storage service carries the bytes and does not choose them. Its name gives it no grant: it receives the grants of its nickname in the disk grant table. A disk process is not a package: it has no signer and no version, and nothing is installed.

The design: `docs/MODULE_CONTRACT.md`, "A module from a disk".

Do not use: installed program, side-loaded program.

### Module file service

The module file service is the module `module_files`: it stores a module file that a web server gives in the store `module_files` of its principal, and lists the files of that store with the hash of their bytes.

A developer adds a process to a machine that runs, with no disk from the modus tool. In the console, `module_files.receive(nickname, path)` gives the hash of the bytes that came, then `start_from_disk(nickname, hash)` starts them. `module_files.list()` gives each file with the hash that the service computes again. The service starts no process and proves nothing: the root service checks the bytes against the hash. It is not a package manager: it reads no signature, version or dependency.

The design: `docs/MODULE_CONTRACT.md`, "A module from a disk".

Do not use: package manager, installer, downloader.

### Import scan

An import scan is the read of the store `module_files` of a principal by the service `disk_processes`, to find each import of a disk process that the boot image does not hold by the BLAKE3 hash of the bytes of a file.

A developer puts a process and its libraries in `module_files` under any nicknames. At start, `disk_processes` reads entries into memory lent by the root service and keeps those matching an import hash; the root service revokes each loan, recomputes the hash, and passes the kept files to the loader beside the boot image. A missing hash refuses the start. The scan trusts no name or hash from storage. It is not a search path: only bytes matching the import hash are kept.

The design: `docs/MODULE_CONTRACT.md`, "A module from a disk".

Do not use: dependency resolution, library lookup, search of an import.

### Module space

A module space is the set of modules that a loader put in one process, each module one time.

Two modules that import a third one call the same copy of it: the module space counts the uses of each module. A module that another module of the space uses stays when its caller unloads it; a module with no use leaves, and its imports lose one use. `system.module_space_release` removes a module; when the kernel refuses the removal, the load error has the stage Unmap.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading".

Do not use: link map, address space (for this).

### Load error

A load error is the record of a load that failed (`module.Load_Error`, 392 bytes): the stage, the module that was being loaded, the import, a replacement on the path, the export, and the two descriptions that differ.

A load error is the error record of the loader. It names modules by hash and by name, because the caller of a call host does not have these names. Zero is "no error", and the caller owns the record. `system.load_error_text` writes it as sentences, for example "error: agenda imports calendar, and its replacement calendar_changed fails the check". A caller that gives a table of error details receives one load error for each import that is missing or has the wrong hash.

The design: `docs/MODULE_CONTRACT.md`, "The error of a load".

Do not use: exception, errno, error message.

### Stop report

A stop report is the record that the kernel keeps of a process that stopped on a fault (`op.Stop_Report`): the stop cause, the vector, the instruction, the address, the module record of the module that ran, and the stack trace.

A stop report replaces a core dump. It is small and typed, and the kernel writes it at the fault, from the frame of the thread, its frame pointers and the module records of the process. The holder of the process handle with the right Read reads it with `Process_State`. The kernel writes one for the stop causes `Fault`, `Not_Committed` and `Cannot_Return`; another stop leaves it zero. Example: the console prints "error: the instruction is at offset ... of calendar_fixed ...".

The design: `docs/MODULE_CONTRACT.md`, "A fault: the stack trace".

Do not use: core dump, crash report, signal info.

### Kept stop report

A kept stop report is the copy of the stop report of a disk process that the root service keeps after the process stopped on a fault (`disk_process.Kept_Stop_Report`), with the hash of its module file.

The root service holds the only handle of a disk process and closes it at the reap, so the kernel forgets the stop report. The copy keeps the frames that a module record holds, and no other word of the memory of the process. `stop_report("visitor")` in the console asks the debugger service for it, with no attach; the service names each frame by its procedure and its line. It is not a log: a new fault of the nickname replaces it, and a run with no fault removes it.

The design: `docs/MODULE_CONTRACT.md`, "The debug object of a disk process".

Do not use: crash log, saved stop report.

### Refused return

A refused return is a return of the kernel to a thread that the processor refuses at `iretq`: the kernel stops the process of the thread, as its own fault, with the stop cause `Cannot_Return`.

The kernel returns to a process only with `iretq`, and checks the frame before each return: an instruction address at or above `USER_END`, or a stack address that is not canonical, cannot pass. A fault of the `iretq` itself is a fault of the thread, not of the kernel: the stop report has the refused address, and the machine goes on. A refused return can come from a frame that a process wrote with thread control, which checks the frame first.

The design: `docs/ARCHITECTURE.md`, "The return to a process".

Do not use: bad iret, iret fault.

### Error record

An error record is the record of 56 bytes that a call that failed gives back to its caller (`errors.Error_Record`): what is wrong, which argument, the value that it had, the limit, and what the system found.

An error record replaces `errno`, exceptions and error texts. A status stays the fast answer; the error record explains it. It is a value of the call, in memory that the caller owns: no global last error, no text. A kernel operation gives it in its completion record, a ring of a service in a completion, and an export at an address that the caller gives. `system.error_text` writes one sentence from it, for example "Memory_Map: the argument memory, handle 0x30004, has the rights Give Read; the operation needs Read Write".

The design: `docs/MODULE_CONTRACT.md`, "The error record".

Do not use: errno, exception, error code, detail record, error message.

### Error detail

An error detail is one thing that a call that failed has to say, as one record of the error form of the call: an error record for an export and a kernel command, a load error for the loader.

An error record holds one failure: the first argument that is wrong. A caller that wants each failure gives a table of error details, and the callee appends one detail for each thing that it finds, in order. The error record of the call is the first detail, so a caller with no table receives the same first answer.

Example: the console gives a table of 16 details to each command, and prints each detail after the error when there is more than one.

The design: `docs/MODULE_CONTRACT.md`, "The table of error details".

Do not use: sub-error, cause, inner error, error list, diagnostic.

### Table of error details

A table of error details is an optional Append table of error details, in memory of the caller: the last parameter of an export that has an error record, or the table that a kernel command names in its last value.

The callee writes the details that fit, and the count is the count of all the details. With no table, the call gives its error record only. On success the callee does not touch the table, so the path of success costs nothing. In Odin the parameter is `details: ^system.Table_To_Append(errors.Error_Record)`. A kernel command names its table with a bit of its kind, through `system.call_with_error_details`; the kernel then writes one detail for each argument that it finds wrong.

The design: `docs/MODULE_CONTRACT.md`, "The table of error details"; for a kernel command, "Kernel operations".

Do not use: error list, error buffer, error stack, error chain.

### Error kind

An error kind is the first field of an error record: what is wrong (`errors.Kind`).

Examples of kinds: an empty argument, a handle that was revoked (`Handle_Ended`), a handle without a right (`Handle_Rights`), a budget that cannot pay (`Budget`), a value out of range (`Bad_Value`), a table that is full (`Full`). Each kind fixes the meaning of the fields `limit` and `found`. Each status of the kernel has its kinds; a kind that does not explain the status becomes `Refused`, an honest "no more detail".

The documentation of an export names the kinds that it gives, and `manual` shows them.

The list: `src/library/modus/contract/errors/errors.fm`.

Do not use: error code, errno value, exception type.

### Frame pointer

A frame pointer is the register `rbp` of a function: the address of its frame on the stack, where the frame pointer and the return address of its caller are.

Every module keeps frame pointers, so that the kernel, a debugger or a profiler walks the stack with no unwind tables and runs no code of the process. The modus tool compiles each module through LLVM with `--frame-pointer=all`. The cost, measured: the code of `console` is 0.45 % larger, and a call through an import slot is about 0.4 ns slower.

The rule: `docs/MODULE_CONTRACT.md`, "Closed rules".

Do not use: base pointer, frame record.

### Stack trace

A stack trace is the list of the return addresses of the calls that led to a fault, from the frame pointers, each with the module record that holds it.

The kernel writes the stack trace into the stop report: frame 0 is the instruction, and each next frame is a return address. The walk stops at 16 frames, or at a frame pointer that is 0, not aligned, not above the one before, or not memory of the process. A reader names each frame "module + offset"; the modus tool names the function from the linked file of the module.

The design: `docs/MODULE_CONTRACT.md`, "A fault: the stack trace".

Do not use: backtrace, call stack (for this), unwind.

### Module record

A module record is what the kernel keeps of one module in a process (`op.Module_Record`, 88 bytes): its base address, its size, its hash, the hash that a replacement put it in place of, and its module writer.

The loader writes the record with `Process_Module` after it mapped the module. The kernel does not read the module: the record is what the loader asserts. The kernel uses it to name the module of a fault address and of each frame of a stack trace, and `Inspect` gives the records of a process. A process has at most 64 module records (`op.PROCESS_MODULE_CAPACITY`).

The module records of a process that runs are its identity: `manual.running()` and `manual.edges()` read them.

The design: `docs/MODULE_CONTRACT.md`, "2. Loading".

Do not use: link map entry, loaded image list.

### Module writer

The module writer of a module record is the party that wrote it: the process itself (`process`), or a holder of its process handle with Control, its starter (`starter`).

The kernel sets it at each `Process_Module`, from the caller and the target. A process cannot replace or remove a record of the writer `starter`, or map memory at its addresses. So a record of the writer `starter` names the code that the starter put there, and a record of the writer `process` is what the process says of itself. Example: the root service starts `imports`, whose module has the writer `starter`; `imports` loads `calendar`, whose record has the writer `process`. It is not the `system.Writer` of a text.

The design: `docs/MODULE_CONTRACT.md`, "The writer of a module record".

Do not use: owner, author.

### Table

A table is a set of records of one record description that follow each other in memory, with their count.

The table is the unit of data of the system. The console holds a table as one value and passes it to the next function with no parsing. The callee writes a Table result in memory of the caller, with the count of the full table: a count above the capacity means that the table did not fit. A record of a table holds no Handle field. Example: `monitor.processes()` gives a table of `Process` records.

The rules: `docs/PROPERTIES.md`, "12. Module metadata in flat tables, read through functions", and `docs/PROPERTIES.md`, "19. A command is a function: no text between processes".

Do not use: list, array (for this), result set, rowset, data frame.

### Table parameter

A table parameter is a parameter of an export of the type Table: records of one description in memory of the caller, with a direction.

A table parameter lets a call work on many records at once with no copy in a direct call. In a direct call the callee receives the address of a table place and works in the memory of the caller. In an isolated call the caller copies the records into the call region, or lends a memory object when they do not fit; the receiver checks every offset and count before the export runs.

Example: the cryptography module seals N packets in one call: `seal(packets: Table(Packet, Change), bytes: Bytes(Change), key: Key)`.

The design: `docs/MODULE_CONTRACT.md`, "Tables and bytes as parameters".

Do not use: array argument, buffer argument, list parameter.

### Bytes

Bytes is a parameter type: bytes with no description, in memory of the caller, with a direction.

Bytes is a table parameter whose record is one byte. The bytes need not be UTF-8: they can be the bytes of packets or of a picture. A Text is the read-only form of UTF-8 for a reader; Bytes is the form for data. In Odin the types are `^system.Bytes_To_Read`, `^system.Bytes_To_Change` and `^system.Bytes_To_Append`.

The design: `docs/MODULE_CONTRACT.md`, "Tables and bytes as parameters".

Do not use: blob, buffer, byte array, binary.

### Enum parameter

An enum parameter is a parameter of an export of the type Enum: one member of a closed set, whose members the module file names.

An enum parameter lets each front end read one description of a closed set: the console completes the members and refuses a wrong one before the call, and the palette shows one button for each member. In Odin the type of the parameter is the enum itself, `keyboard_layout: settings.Keyboard_Layout`, with a backing type of 1, 2, 4 or 8 bytes. An enum parameter is not a Text that names a value, and not an Integer: a number of another set is refused.

Example: `settings.set(keyboard_layout = .french)`.

The design: `docs/MODULE_CONTRACT.md`, "Enum parameters".

Do not use: choice parameter, keyword parameter.

### Member

A member is one value of an enum that a module file describes: a name in lower case and the value that a call carries.

A line of the console names a member after a dot, `.french`, and never by its number: the Enum parameter that receives it gives its enum, and the console writes the value of the member of that name. A member of a contract enum in a condition, `level = Warning`, is the name of a status field, with no dot.

Example: `.united_states` and `.french` are the members of `Keyboard_Layout`.

The design: `docs/MODULE_CONTRACT.md`, "Enum parameters".

Do not use: enumerator, enum case, enum variant.


### Flag set

A flag set is a set of members of one enum, written with `|`: `.Read | .Write`, with no member twice and no order.

A parameter of the type `Enum_Set` takes one, and a call carries it as one word whose bit n is the member of value n, as a `bit_set` of Odin. One member alone is a set of one. A set given to an Enum parameter is refused, and so are two enums in one set. It is not a list, which keeps an order.

The design: `src/md/features/flag_sets.md`.

Do not use: bit mask, flags (for this), options.
### Display text

A display text is the text that a principal reads for a member, for one language tag, which a module file holds apart from the name of the member.

The palette shows it on a button and in the name of an entry, and the completion beside the name of the member. A line never types it: the line types the name, so a line means one thing in each language. A member with no display text shows its name. A translation adds rows of another language to the table `Member_Texts`, with no change of the code or of the names.

Example: the scale `.fourteen_eighths` has the English display text "1.75".

The design: `docs/MODULE_CONTRACT.md`, "The display text of a member".

Do not use: member label, member caption, member alias.

### Getter

A getter is the export that an Enum parameter names in its module file to give the member in use: it takes no parameter, gives no error record, and gives the same enum.

The palette calls the getter of each row of buttons when it opens, and marks the member that it gives. The pairing of a parameter and its getter is written in the module file, from the attribute `enum_getters` of the source: no reader finds a getter by its name. A getter is not an export that a call must make before the setter.

Example: `settings.keyboard_layout()` is the getter of the parameter `keyboard_layout` of `settings.set`.

The design: `docs/MODULE_CONTRACT.md`, "Enum parameters".

Do not use: accessor, property getter.

### Optional parameter

An optional parameter is a parameter that a call may leave out: it crosses as a Presence word, then its value.

`Absent` (0) leaves it out and `Given` (1) gives the value, zero included; the export refuses any other word (`module.optional_member_of_arguments`, `module.optional_integer_of_arguments`). An Integer, a Handle or an Enum can be optional. The byte of the parameter in `Function.parameter_needs` says Optional; in the source, a parameter `<name>_presence: module.Presence` comes just before it. The last parameter of a built-in command that a call may leave out is a fact of that command, not of the format.

Example: `settings.set(font = .spleen)` leaves out the six other settings, which keep their values.

The design: `docs/MODULE_CONTRACT.md`, "Optional parameters and the settings of a parameter".

Do not use: default parameter, nullable parameter, absent word.

### Setter

A setter is an export whose optional parameters are settings: each parameter names its getter, and a call changes the settings that it gives and no other.

Settings that one rule binds (the hour of light before the hour of dark) are parameters of one setter, so a call changes both or neither. A setter serves only a caller that acts for the principal; it refuses a value out of its range and a locked value, with an error record, and changes nothing. A reset export makes a chosen value absent again. A setter is the one door of a setting besides the plan.

Example: `settings.set(font = .spleen, scale = .sixteen_eighths)`.

The design: `src/md/features/module_settings.md`.

Do not use: configure command, property setter.

### Choices export

A choices export is a table export that a parameter names in its description to give the choices of an open set: the identity and the display text of each.

It is the getter of an enum for a set that the code does not know: the fonts of the boot image, the screens of the machine. A value of such a parameter is the identity of a choice, never its place in the list, so a list that changes moves no value. A kept identity that the list no longer holds stays kept. The console completes from it, and the window of settings draws its rows.

The design: `src/md/features/module_settings.md`, "The description of a parameter".

Do not use: dynamic enum, options list.

### Instances export

An instances export is a table export that a parameter names in its description to give the instances that a setter takes as its first argument: a screen, a keyboard, a store.

An instance is a stable identity that the owner computes from its device or its object. The owner keeps one value for each instance, in memory that its budget pays: no count is fixed. The value of an instance that is absent stays kept, and holds again when the instance comes back.

Example: `display.set_for(screen, scale = .sixteen_eighths)`.

The design: `src/md/features/module_settings.md`, "The description of a parameter".

Do not use: per-device setting, relocatable schema.

### Direction

A direction says what the callee does with the memory of a table parameter or of a Bytes parameter: Read, Change or Append.

- Read: the callee reads the records from 0 to the count, and writes nothing.
- Change: the callee reads and writes the records from 0 to the count; the count stays.
- Append: the callee writes after the count, up to the capacity, and gives the count of the full answer, also the records that did not fit.

Read is the zero direction because it has the least power. A lent memory object gets the rights of the direction. A replacement whose export has another direction fails its check.

The design: `docs/MODULE_CONTRACT.md`, "Tables and bytes as parameters".

Do not use: mode, access, in/out, intent.

### Table place

A table place is the record of 24 bytes `{address, count, capacity}` in memory of the caller that names the memory of a table parameter or of a Bytes parameter in a direct call.

The callee receives the address of the table place in one register. Count and capacity are in records (in bytes for Bytes). No record size travels with the place: the caller and the callee have the same description, because the import names the exact module. In an isolated call the field of the argument record has 32 bytes in its place: the start, the count, the capacity and a lent memory object or 0.

The design: `docs/MODULE_CONTRACT.md`, "Tables and bytes as parameters".

Do not use: descriptor, span, fat pointer, buffer record (for this).

### Information function

An information function is a function that reads the flat tables of modules, the module records of the kernel or the replacement table, and fills a table in memory of the caller (`src/library/internal/manual/information`).

The information functions replace a database of modules. They allocate nothing and keep no state; each one reads the tables in a line and gives records. The manual service exports them, so the console can combine them: `manual.running()`, `manual.edges()`, `manual.check()`. A new kind of question is a new function, or a combination of functions in the console.

The rule: `docs/PROPERTIES.md`, "12. Module metadata in flat tables, read through functions".

Do not use: query, reflection API, introspection.

### Catalog

A catalog is the input of an information function: the modules that a process can see, and the replacements of the machine.

A catalog is the boot image that the process was granted and the records of the replacement table. An information function sees nothing else: a process with no grant of the boot image has an empty catalog.

Do not use: registry, repository, package database, index.

### Problem

A problem is the error value that a reader of input that nobody checked gives for a rule that the input breaks: the kind, the place, the byte, the bad value and its limit.

A problem is the error record of a parser of hostile bytes. An information function gives one for a module file (`information.Problem`): the table and the record of the module, and the byte of the file. The network service gives one for a frame (`datagram.Problem`): the layer of the frame and the byte. Example: `manual.check` gives a problem for a Table parameter whose record has a Handle field.

Do not use: exception, errno, error code.

### Boot image

The boot image is the one block of data that the boot program loads with the kernel: the modules of the first processes and the resources, each with its name and its hash.

The boot image starts the system with no file system. Its header has a table of modules and a table of resources (`src/library/modus/contract/boot_info`), each entry with a name, the BLAKE3 hash of the bytes, the offset and the size. The boot program checks each entry against the system description before the kernel starts, and the root service checks them again. The root service is the load source of the first processes; another process receives the boot image only by the grant `Image`.

The design: `docs/ARCHITECTURE.md`, "U2b. Resources of the boot image".

Do not use: initrd, ramdisk.

### Position-independent

Position-independent code runs correctly at any address with no change to its bytes.

All code of the system is position-independent: a module reaches its own data relative to the instruction, and another module through an import slot. The loader writes only data (the rebases and the import slots), never code. So code pages stay shared and never writable.

The rule: `docs/PROPERTIES.md`, "10. One code module".

Do not use: relocatable, PIC, PIE.

### Scalar form

The scalar form of a procedure computes one value with one instruction, in the general registers.

The scalar form is the reference of each vector form of the same procedure, and the code of a target with no vectors. A host test compares the two forms for every input that it can reach: they must give the same bytes.

The rule: `docs/SIMD.md`, "1. The rule of the same bytes".

Do not use: plain C version, fallback (for this), slow path.

### Instruction template

An instruction template is an `asm` procedure of Odin: instructions of the processor, with parameters and results in registers that it names, that the compiler puts in the code of each caller with no call and no return.

The kernel writes its small instructions this way: ports, model-specific registers and control registers. Code that owns the stack or the frame stays in the assembler file `src/modulus/processor.asm`.

The design: `docs/ARCHITECTURE.md`, "The instructions of the kernel".

Do not use: inline assembly, intrinsic (for this), asm helper.

### Vector form

A vector form of a procedure computes several values with one instruction, in the 128-bit registers of SSE2, and gives the same bytes as its scalar form for every input.

The system has one vector width, SSE2, which every x86-64 processor has, so a vector form needs no test of the processor. An AVX2 form was measured and lost to the SSE2 form for the blend of a glyph and for BLAKE3, so the system has none. The kernel has no vector code at all.

The design: `docs/SIMD.md`, "2. One form: SSE2".

Do not use: SIMD version, kernel (for this), fast path, intrinsics version.

### Debug object

A debug object is the file that names the procedures, the source lines, the types and the variables of the code of one module, so that a reader can turn an address of the module into a name and a line, and a debugger can show a variable.

A module names only its exports. With the debug object, the frame "fault + 0x1478" reads "fault::three + 0x8 in fault (src/modules/demonstrations/fault/main.odin:15)". The modus tool writes it at the build from the DWARF of the linked file, so the system reads no DWARF: a process reads only sorted tables of fixed records. The object names its module by the hash of the module file; the bytes of the module are the same without it. It is not the whole debug information of the compiler.

The design: `docs/MODULE_CONTRACT.md`, "Debug information".

Do not use: symbol file, PDB, dSYM, debug info (for the file), symbols.

### Procedure table

The procedure table is the table of a debug object that gives, for each procedure of the module, its start, its size and its name with its package.

The records are sorted by their start and never overlap, so a reader finds the procedure that holds an offset with one binary search (`debug_object.place_of`). A name holds only visible ASCII characters, so a hostile name cannot forge a line of the log or of a terminal. Code that the compiler inlined has the name of the procedure that holds it. Example: the name `fault::three` has the package `fault`. It is not the Functions table of the module metadata, which describes the exports only, for callers.

The design: `docs/MODULE_CONTRACT.md`, "The debug object".

Do not use: symbol table, function table.

### Line table

The line table is the table of a debug object that gives, for each range of the code of a module, the source file and the line that the code comes from.

The code from the offset of a row up to the next row comes from its line. The rows are sorted by their offset, so a reader finds the line of an instruction with one binary search. A row with the file 0 says that the code after it has no source line. For a return address the reader looks up the byte before it, so the line is that of the call. Example: the machine test checks that the stack of `fault` names the lines 15 and 20 of `src/modules/demonstrations/fault/main.fm`.

The design: `docs/MODULE_CONTRACT.md`, "The debug object".

Do not use: line program (the form of DWARF that the tool reads), line info.

### Type table

The type table is the table of a debug object that gives, for each type that a variable of the module uses, its name, its size, its kind, and what it is made of.

A debugger needs the type of a variable to show its bytes as a value: an integer, a record with its fields, the name of an enumeration value. The fields of the records are in the field table, and the named values of the enumerations in the enumeration value table. The type 0 is "no type". A type can name itself through a pointer, so a reader bounds the depth that it follows. It is not the Records table of the module metadata, which describes the records of the exports, for callers.

The design: `docs/MODULE_CONTRACT.md`, "The types and the variables".

Do not use: type info, type section, DWARF types.

### Global table

The global table is the table of a debug object that gives, for each global variable of the module, its name, its address in the memory of the module, and its type.

A record has 16 bytes. The address is an offset from the address where the module is mapped. The name has its package (`errors::UNIT_NAMES`). The records are sorted by their address, then by their name. A static variable of a procedure is in the table; a variable of a thread and a variable that the link dropped are not. `debug_object.global_by_name` finds a global with one pass over the table.

The design: `docs/MODULE_CONTRACT.md`, "The types and the variables".

Do not use: data symbols, static table.

### Variable table

The variable table is the table of a debug object that gives, for each parameter and each local variable of a procedure, its name, its type, a range of instructions, and its variable location in that range.

A variable that the compiler moves has one range for each variable location. A reader finds the variables of the procedure of an instruction with binary searches (`debug_object.variable_range_of_offset`), then takes for each one the range that holds the instruction (`debug_object.variable_at`). A variable that is readable nowhere has one range that is "not readable". Example: at the first instruction of `fault::three`, the parameter `address` is a `uintptr` in the register 5 (`rdi`).

The design: `docs/MODULE_CONTRACT.md`, "The types and the variables".

Do not use: locals table, scope table, symbol table.

### Variable location

A variable location is where the value of a variable is in one range of instructions: in a register, or in memory at a register plus an offset.

A location is in a register, in memory at a register plus an offset, or "not readable". "Not readable" says that the debug information of the compiler gives no location that the table describes; the tool never guesses one, and a debugger shows "not readable". A location is true for the innermost frame; for a frame of a caller only a location from the frame pointer is readable. It is not a place of the storage service, and not the place (procedure, file, line) that `debug_object.place_of` gives.

The design: `docs/MODULE_CONTRACT.md`, "The types and the variables".

Do not use: place (for a variable), location expression (the form of DWARF that the tool reads), storage (for a variable).

### Debug image

The debug image is one file that holds the debug object of each module of a build, in the form of a boot image, so that the processes of a machine can name the procedures and lines of every module.

The modus tool writes it as `build/debug.image` and copies it to the boot volume beside the boot program. The boot program reads it and does not verify it, because no code comes from it; a start with no debug image gives no names. The root service maps it read-only in each process with the grant `Debug_Image`, which finds an object with `system.debug_object_of`. It is not part of the boot image, so a change of a debug object changes no signature and no measure of the trusted boot.

The design: `docs/MODULE_CONTRACT.md`, "Where the debug objects are".

Do not use: symbol server, debug archive.

### Module file writer

The module file writer is the contract package that writes a valid module file from its parts: the segments, the exports, the imports, the import slots, the rebases, the records, the log facts and the budget.

Its package is `std:binary/modus` (vendored in `vendor/std/binary/modus`). The tool and each program of modus that writes a module compile it in, so the format has one writer. It writes into memory that the caller gives, with no allocator and no kernel operation, and refuses a part that a loader or a reader would refuse. The tool fills its parts from the compiled image; an assembler fills them from its labels. It is not the module writer of a module record.

The design: `src/md/features/first_compiler.md`; the guide: `docs/MODULE_CONTRACT.md`, "The module file writer".

Do not use: module writer (for this), linker, emitter.

### Assembler

The assembler is the module `assemble`, which reads a text of x86-64 assembly and writes a module file into a memory object that its caller lends.

It takes AT&T syntax plus modus directives (`section`, typed `export`, `byte`, `quad`, `zero`, `align`, `unit`, `global`). A `quad` of a label writes a rebased address. Its package `internal:assemble/assembler` drives the module file writer and refuses invalid text whole with line and column. It is the first program of modus that writes a program, not the host assembler of the build.

The design: `src/md/features/assembler.md`; the guide: `docs/MODULE_CONTRACT.md`, "The assembler".

Do not use: compiler (for this), asm.

### Numeric local label

A numeric local label is a label of the assembler that is one digit, `0:` to `9:`, which a text can define many times, and which an operand names by its direction: `1f` for the next definition of `1`, `1b` for the last one.

A compiler writes it for a short loop or a jump over a few instructions inside one template, where a unique name needs a counter: `chibicc` writes `1:` and `jmp 1b` in `alloca`, and `je 1f` after `lock cmpxchg`. The assembler resolves `Nb` at the operand and `Nf` at the next definition of the digit; a `1f` with no `1:` after it, or a `1b` with none before it, is refused with the place of the operand. It is not a name: `f1` is an ordinary label, and `10:` is refused.

The design: `src/md/features/assembler.md`, "The syntax: AT&T".

Do not use: temporary label, anonymous label, local symbol.

### Assembly unit

An assembly unit is the part of a text of the assembler that a `unit` directive starts, up to the next one: the text of one C source of a program.

A label belongs to the unit that names it, so two units can each define `helper` or `.L..0`, as two C sources can each have a `static` function of one name. A program of several sources is one text: each output of the C compiler starts with `unit`, and the units follow each other. A unit starts in the section code. It is not a module: the units of a text are one module.

The design: `src/md/features/assembler.md`, "The units of a program".

Do not use: object file, compilation unit (for this), section.

### Global label

A global label is a label that a `global` directive of its assembly unit names, which each other unit of the text reaches by its name.

A unit that names a label that it does not define takes the place of the global label of that name, once the text is read. The C compiler writes `global` for each function and each variable that is not `static`: C calls that external linkage. Two units that make one name global are refused. It is not an export: an export is what the callers of the module reach, and a global label what the other units of its text reach.

The design: `src/md/features/assembler.md`, "The units of a program".

Do not use: global symbol, extern, public label.

### Module from memory

A module from memory is a module whose file the console copies from a memory object and runs in a call host, with no file of the boot image.

The command is `a = isolate_memory(name, memory, size)`. The console checks the copy with `module.validate`, writes its BLAKE3 hash on the log, and gives the call host the copy as its one file, so such a module takes no import. Its exports become commands under `a.<name>`, as after `a = isolate(...)`. A module that the assembler wrote is one. It is not a disk process: no store holds it, and the root service does not start it.

The design: `src/md/features/assembler.md`, "The machine step: a module from the memory of the console".

Do not use: dynamic module, loaded file.

### C compiler

The C compiler is the module `c_compiler`, which reads a C source and writes a text of assembly that the assembler takes, into a memory object that its caller lends.

It is `chibicc`, ported: its source is an outside source with six patches. Its export is `compile(source, output)`. Each function of the source that is not `static` becomes an export of the text, with its `int` and `long` types as Integers. It compiles itself (`modustool c-self-host`). A call host compiles one source. It is the stage after the assembler in the native tier of the bootstrap. It is not the compiler of the host that builds the system.

The design: `src/md/features/c_compiler.md`; the guide: `docs/MODULE_CONTRACT.md`, "The C compiler".

Do not use: cc, toolchain.

### Thin libc

The thin libc is the C library that a ported C program compiles in: the procedures that the program calls, over memory that the caller lends and streams in memory, with no system call, no path and no clock.

There are two. The one of `chibicc` pushes on an arena where `free` ends nothing, and `fopen` reads a table of files. The one of SQLite, Lua and zstd has a heap that releases memory, `setjmp`, and the elementary functions of `math.h`. It is not a C library of the host.

The design: `src/md/features/c_compiler.md`, "The thin libc" and "The C programs".

Do not use: C runtime, standard library (for this).

### Declaration

A declaration is a tree of a store whose root holds one text entry in Lex, with the extension `.lex`, whose value is one record.

A declaration describes a system, a session or a lexicon, in the manner of Nix, and has a hash, as a module has. A sandboxed evaluation process reads its text in the evaluation mode `declaration` and gives typed values only: a plan, a table of recipes, the console of a project. Its evaluation has no effect. Example: `kernel = declaration(here())`. No service reads it.

The design: `src/md/features/declarations.md`.

Do not use: configuration file, flake, script.

### Declaration reference

A declaration reference is the value of a declaration at the console: the hash of the declaration, a chain of field names, and the records that a `with` composed with it.

The console never evaluates the text of a declaration. `kernel.tools` gives a reference, and a command that needs its value, such as `recipes.build`, gives the reference to its service, which has an evaluation process force it. A variable keeps the reference, never a thunk, so a declaration of any size takes one of the 16 variables. It is not a pin, which is the hash that a declaration input resolved to.

The design: `src/md/features/declarations.md`, "One parser, one lazy evaluator, two modes".

Do not use: handle (for this), pointer, thunk (for this).

### Canonical output

The canonical output is the value of a declaration as the evaluator writes it: a header, then each value as a tag and its bytes, with the fields of a record in the byte order of their names.

The evaluation process gives it to its caller, which checks it whole before it reads it (`declaration_eval.output_validate`). Its bytes are the same for the same value, whatever the text that gave it, so a hash of it names the value. A refusal has the same header, with its failure kind and its place. It is not the text of the declaration.

The design: `src/md/features/declarations.md`, "Text stops at the evaluation".

Do not use: serialization, dump, AST.

### JSON projection

The JSON projection is the JSON form of the canonical output of a declaration, which `modustool lex eval --json` writes on demand for a program of the host.

A text, an integer within ±(2^53 − 1), a boolean, a list and a record are their JSON forms; each other kind is an object with one key that starts with `$` (`{"$hash": "blake3:..."}`), which no field of a record can have. Two values never have one form, and a function has none. It is never stored: Lex stays the one source of the value.

The design: `src/md/features/lex_json_projection.md`.

Do not use: JSON export, JSON lock, conversion.

### Plan

A plan is the typed record that an evaluation gives and the root service applies: the hashes of modules, start rows, wirings, rows of the disk grant table, settings and a substitution policy.

A plan names each object by its hash, so the root service never resolves a name. `plan { … }` is a value with no effect; `plans.apply(p)` shows the difference of its grants against the current applied plan, then applies it. A plan runs nothing, and it is no text.

The design: `src/md/features/declarations.md`.

Do not use: configuration, profile, manifest.

### Applied plan

An applied plan is a plan that the root ring command `Apply` wrote in the store `applied_plans` of a principal, with its number.

Each `plans.apply` writes the number after the highest one, then names it in the row "current plan" of the disk grant table: that write makes it current. `plans.rollback()` names the applied plan before it again, once the principal accepts its difference, and writes no plan. The applied plans that the store keeps are roots of the garbage collector of `module_files`. It is not a generation, which numbers a commit.

The design: `src/md/features/declarations.md`.

Do not use: generation (for this), profile, system list.

### Pending apply

A pending apply is a plan that `plans.apply` showed on the trusted display and that waits for the decision of the principal.

`plans.apply` gives a ticket, the serial of the dialog of the difference. `plans.apply_poll(ticket)` reads the decision: a plan that the principal accepted becomes the next applied plan, and a refused one changes nothing. A principal has one pending apply at a time, and the service drops it, uncommitted, when its dialog closed with no poll. It is no applied plan: no store holds it.

The design: `src/md/features/declarations.md`, "Apply, the difference and the rollback".

Do not use: draft plan, staged plan, proposal.

### Pending rollback

A pending rollback is a rollback that `plans.rollback` showed on the trusted display and that waits for the decision of the principal.

`plans.rollback` gives a ticket, the serial of the dialog of the difference back to the selected applied plan. `plans.rollback_poll(ticket)` reads the decision: a rollback that the principal accepted makes that applied plan current, and gives principal 0 its role holders; a refused one changes nothing. A principal has one dialog at a time: a pending apply and a pending rollback refuse each other. It writes nothing in the store until it commits.

The design: `src/md/features/declarations.md`, "Apply, the difference and the rollback".

Do not use: staged rollback, rollback request.

### Catalog declaration

A catalog declaration is a declaration whose value is a record of recipes, modules and functions.

A declaration takes the recipes, the tools and the functions that it uses from catalog declarations. The catalog of the system is the output `catalog` of the lexicon of modus, which a lexicon takes as any input: `modus.catalog.c.module(here(), "tool.c")`. It holds recipes, never the hash of a result. `gt.overlay(modus.catalog)` and `modus.catalog with { odin = … }` give a new catalog declaration. It is not the catalog of an information function, which is the modules that a process can see.

The design: `src/md/features/lexicon_inputs.md`, "The catalog of modus is an output of the lexicon of modus".

Do not use: catalog (for this), package set, registry, channel.
### Declaration input

A declaration input is a declaration that a lexicon or a plan names in its record `inputs`, with the place that it comes from: a source with its address, or one exact declaration by hash.

`declaration(hash)` names one exact declaration; `github("owner/repository")` names the default branch of a repository. The evaluation takes the hash of each from its pin, never from the network, and a parent can replace it with an input override. No input is a name that the machine resolves. It is not an input of a recipe, which is a tree that a builder reads.

The design: `src/md/features/declarations.md`, "Declaration inputs and pins".

Do not use: input (for this), dependency, flake input.
### Pin

A pin is the tree hash that a declaration input resolved to, with the identity of its state in its format, kept in `pins.lex` of the source tree of a lexicon or in a plan.

`pins.lex` is a record literal of Lex in the canonical pins form, one block for each input, so a review sees each input that moved. An evaluation reads the pins and never the network, so one declaration gives one plan. The tree hash of a lexicon covers `pins.lex`. An override whose value is an input source has a nested pin under its path. Only `lexicons.update` writes it, and on the host `modustool pins update`; `lexicons.inputs(kernel)` shows each pin. It is not a pinned key of TLS.

The design: `src/md/features/declarations.md`.

Do not use: lock file, lock entry, `flake.lock`, pinned key (for this).

### Canonical pins form

The canonical pins form is the one text of `pins.lex` that a tool writes for a set of pins: one pin for each block, one field for each line, in the byte order of the names, with no comment and no expression.

`modustool pins update` and `lexicons.update` write it with one writer, the contract package `lexicon_pins`, and `modustool pins check` refuses a `pins.lex` that is not byte for byte its canonical rewrite. The reader of `pins.lex` in Nix reads this form only, line by line, so it needs no parser of Lex. A pin holds `address`, `commit` and `tree`, and the other fields that its resolve wrote. A lexicon with no input has the pins `{}`.

The design: `src/md/infrastructure/host_pins.md`.

Do not use: lock format, normal form (for this).

### Transient catalog

The transient catalog is the catalog declaration of the release that a machine runs, which the console names `catalog`: the output `catalog` of the source of modus that its boot image names.

A system update changes it. Only the console reads it: a plan written at the console records its hash. A declaration has no name `catalog`, so a lexicon does not move when the system moves; it reads `modus.catalog` at a pinned release. It is not the output `catalog` of the lexicon of modus.

The design: `src/md/features/lexicon_inputs.md`, "The transient catalog is in the console only".

Do not use: installed catalog, system catalog (for this), current catalog.
### Sub-lexicon

A sub-lexicon is a lexicon that another lexicon, its parent, reads as one of its inputs.

`lexpkgs` is a sub-lexicon of a lexicon that has the input `lexpkgs = github("sachahjkl/lexpkgs")`. The parent reads its outputs, `lexpkgs.zstd`, and can give one of its inputs another value with an input override. Its own `pins.lex` fixes each input that no override replaces. It is not a folder of the source of the parent.

The design: `src/md/features/lexicon_inputs.md`.

Do not use: dependency, child lexicon, subflake.
### Input source

An input source is the value that a lexicon writes for one input in its record `inputs`, which `lexicons.update` resolves into a pin.

A call of a source function, `github("sachahjkl/lexpkgs")`, and `declaration(hash)` are input sources. The evaluation replaces each one with the declaration of its pin; `declaration(hash)` needs no pin. A `with` on an input source is recorded with it and checked on the value of the pinned tree. It is not the source of a lexicon, `source = here()`, which is its own tree.

The design: `src/md/features/lexicon_inputs.md`, "A lexicon is a fixpoint over its inputs".

Do not use: spec, input spec, flake reference.
### Input override

An input override is a `with` that gives an input of a sub-lexicon another value: `lexpkgs with { inputs.modus = modus }`.

The path is checked at each segment, so an input that the sub-lexicon does not have is refused. The outputs of the sub-lexicon read `inputs`, so they read the new value. The parent writes it in its own `lexicon.lex`; its `pins.lex` holds a pin for it only when its value is an input source. It is not the `follows` of Nix, which is a path in a text.

The design: `src/md/features/lexicon_inputs.md`, "The override".

Do not use: follows, input follow, patch (for this).
### Source function

A source function is a name of the evaluation that gives an input source with the place that it comes from: `github`, `git`, `archive` and `github_release`.

Its first argument is the repository or the address. A reference (`branch`, `tag`, `commit` or `newest_tag`) is optional: with none, the input follows the default branch. `signed_by = ed25519:…` writes the key that must sign the commit or the tag. The service `lexicons` holds the resolver of each kind. It is not a function of a catalog declaration.

The design: `src/md/features/lexicon_inputs.md`, "An input names where it comes from".

Do not use: short name, shorturl, fetcher (for this).
### Source module

A source module is the module that turns the reference of one source function into a modus tree: a resolver that `lexicons.update` runs, and a fetch recipe.

`github`, `git` and `archive` each have one source module, which the service `lexicons` holds. The resolver has a network grant for the host of the address only, and checks the signature of a signed input; the fetch recipe refuses a tree whose hash is not the hash of the pin. A new format is one more source function in a release of the system. It is not a substituter, which gives the output of a recipe.

The design: `src/md/features/declarations.md`.

Do not use: fetcher plugin, VCS backend, remote.

### Release pointer

A release pointer is a record that a publisher signs: a name, a number that only grows, the hash of a tree, and the signature.

A release puts its release pointer on the object cache, and `modustool cache-get … release` checks it against the key of the publisher. No form of Lex follows it: a lexicon takes a release by a signed tag, with `newest_tag` and `signed_by` in its file. It is not a release of the changelog, and not a channel.

The design: `src/md/features/lexicon_inputs.md`, "The release pointer".

Do not use: channel, tag, latest version.
### Lexicon

A lexicon is a tree that a principal shares: `lexicon.lex`, its declaration, `pins.lex`, its pins, and its sources.

`lexicon.lex` holds `lexicon { source = here(), inputs = {…}, outputs = {…}, development = {…} }`. The tree hash covers both files, so a lexicon given by its hash is wholly fixed. Its value is its outputs: `recipes.build(p.tools)`, and an input reads `lexpkgs.zstd`. `lexicons.enter(p)` starts its child console. It is not the work of the repository of modus, which the group Project of this glossary names.

The design: `src/md/features/lexicon_inputs.md`; `src/md/features/declarations.md`, "Lexicons".

Do not use: project (for this), flake, package, workspace.
### Plans service

The plans service is the service `plans`: it gives the commands `plans.apply`, `plans.apply_poll`, `plans.difference` and `plans.rollback`.

It holds the right to send the root ring commands `Apply` and `Rollback` for the principal of the caller, and for no other. The root service computes the difference of a plan itself, so `plans` can hide no grant. It reads a plan through an evaluation process that it starts. The applied plans are in the store `applied_plans`.

The design: `src/md/features/declarations.md`, "The services of the declarations".

Do not use: declarations service, system manager.

### Lexicons service

The lexicons service is the service `lexicons`: it gives the commands `lexicons.new`, `lexicons.update`, `lexicons.enter` and `lexicons.inputs`.

`lexicons.update` runs the resolvers of the source functions and writes `pins.lex` in the store of the lexicon, which the caller gives with Write. `lexicons.new` writes a lexicon on the release that the machine runs. `lexicons.enter` asks the root service for a child console. It acts for the principal of the caller, and cannot apply a system.

The design: `src/md/features/declarations.md`, "The services of the declarations".

Do not use: projects service, package manager, lexicon manager.
### Recipes service

The recipes service is the service `recipes`: it gives the commands `recipes.build` and `recipes.provenance`.

It asks the root service to realise a recipe, from a realisation or by a build in a sandbox, and applies the substitution policy of the principal of the caller. It reads a declaration through an evaluation process that it starts. It cannot apply a system or write pins. It is not a builder, which is the module that a build runs.

The design: `src/md/features/declarations.md`, "The services of the declarations"; `src/md/features/recipes.md`.

Do not use: build daemon, builder (for this).

### Tree reference

A tree reference is a value of Lex that holds the tree hash of a tree and says that it is a tree.

`here()` gives one: the tree of the source of the current lexicon. It is the kind `Tree_Ref` of the output of an evaluation, beside the module file of `module(...)`. A recipe takes a tree reference as an input of the kind Tree, and `declaration(here())` reads the declaration in it. A bare hash literal holds the same bytes and names no kind, so it is no input. Example: `project { source = here() }`.

The design: `src/md/features/application_lexicons.md`, "One identity for a recipe".

Do not use: source hash, directory reference.

### Recipe

A recipe is a builder hash, a table of the names and hashes of its inputs, and a typed argument record: it names how an output is made.

Its hash is the BLAKE3 hash of the builder, the output kind, the source date, the inputs sorted by name with their kinds, and the argument bytes (`plans_recipes.recipe_hash`). `recipe(module(builder), arguments)` is a lazy value of Lex: forcing it gives its hash and builds nothing. A field that is a tree reference or a module file is an input; a bare hash names no kind and is refused. The evaluator and the service `recipes` share one conversion, so both give one hash. `recipes.build` realises it. It is a record, not a script.

The design: `src/md/features/recipes.md`.

Do not use: derivation, build script, makefile.

### Realisation

A realisation is a signed record that says which output a recipe gave: the recipe hash, the output hash, the builder hash, and the key and the signature of its signer.

A machine that holds a realisation and its output skips the build. A realisation is used only when a key that the substitution policy trusts signed it; a fetch needs none, because its recipe holds its output hash. The realisation in a boot image has no signature: the system description covers it (origin `Boot_Image`). Two realisations of one recipe with two outputs give the log fact `Realisation_Disagreement`.

The design: `src/md/features/recipes.md`.

Do not use: build result, cache entry, substitute.

### Recipe object

A recipe object is a blob that holds a recipe: the format header `MODRECIP` with its version, then the canonical bytes over which its recipe hash is computed.

A realisation names its recipe by hash only. A publisher puts the recipe object beside it, and a reader computes the recipe hash again from the blob alone, so the object needs no trust. An object cache keeps a copy under the recipe hash, so the page of a realisation shows the inputs of its recipe. One recipe has one object: inputs in another order are refused. It is not a realisation and not an output.

The design: `src/md/infrastructure/cache_browser.md`, "A realisation and its recipe".

Do not use: recipe file, recipe manifest, derivation.

### Output entry

An output entry is the entry of one name in the output of a recipe, written `r.name` in Lex, and used as a value, an input or a builder.

An input table names it by the recipe hash of `r` and the name, never by its output hash, so an evaluation computes each recipe hash with no build and no cache. Before a build, the service `recipes` realises `r` and gives the builder the object of the entry. The module file of each module of the catalog of modus is the entry `module` of its module recipe: `modus.catalog.modules.console.module`. It is not a module file named by its hash, `module(blake3:…)`.

The design: `src/md/features/recipes.md`, "An output entry as an input".

Do not use: output path, derivation output, build product.

### Module description

A module description is the file `module.lex` in the folder of a module: the one record of its name, its about sentence, its form, its imports, its settings and its placement.

The tool reads it through the Lex evaluator to build the module, and the lexicon of modus reads it to make the module recipe; no other place describes the module. Its value is one record of its fields, or a list of records when one source gives several modules, as the folder of the kernel gives three kernels. The folder of an outside module holds one too, which `modustool module-build` reads. It is not the module metadata, which the build writes into the module file from it, nor the comment before `package`.

The design: `src/md/features/module_descriptions.md`.

Do not use: module manifest, module row, module table, build file (for this), module build file, `module.txt`.

### Module recipe

A module recipe is the recipe of one module in the lexicon of modus, whose output is the tree of its module file and its debug object.

Its inputs are the module folder, the source library, the runtime, the tool, and the entry `module` of each import recipe; its argument is its module description, and its builder is `module_build`, realised by substitution until the toolchain seed adds the guest build. `modus.catalog.modules.console` is one. A release signs one realisation per module recipe, so changing one module re-signs only it and its importers.

The design: `src/md/features/module_descriptions.md`, "One recipe for each module".

Do not use: system recipe, module derivation, module package.

### Module build

The module build is the builder of a module recipe, named by the hash of the context `"modus builder module v1"`, and written `module_build({ … })` in Lex.

No machine runs it yet: the service `recipes` holds no builder of that hash, so a module recipe is realised by a realisation of the local store or of a cache, and a recipe with neither is refused with `Builder_Absent`. When the toolchain seed exists, it runs the module build of the tool in the guest builder, with the seed as an input. It is not the build of the tool on the host, `modustool build`, which writes the module files that a realisation names.

The design: `src/md/features/module_descriptions.md`, "The module build before the toolchain seed".

Do not use: module builder module, build module.

### Tree source

The tree source of an evaluation is the set of objects of the trees that it can reach, each by its hash: the node of a folder and the bytes of a file.

The evaluator walks from the root node so a file exists only when the tree names it; a missing object stops with `Tree_Absent` and its hash. On modus the evaluation bundle holds the objects, verified against their hashes at the border; on the host, the tool serves the git-tracked repository tree. It is not a store: it holds only what one evaluation reads.

The design: `src/md/features/lexicon_inputs.md`, "The evaluation of a declaration reference".

Do not use: tree loader, file source, bundle (for this).

### Lexicon metadata

The lexicon metadata is the set of known fields of a lexicon that say what it gives, under which license and where to read more.

The fields are `about` and `license`, which each lexicon has, and `documentation`, `changelog`, `home`, `issues`, `security_contact`, `funding`, `mark`, `screenshots`, `subjects`, `keywords` and `deprecated`. `lexicons.inputs`, the console completion, the search and the bill of materials read them. A fact that the system holds elsewhere is not a field: the version is in the pin, the repository in the input source, the authors in git.

The design: `src/md/features/lexicon_metadata.md`.

Do not use: package metadata, meta, manifest.

### About sentence

An about sentence is the one sentence, of at most 160 bytes, that says what a lexicon, an output or a module gives its user: the field `about`.

It names no platform and no language. A lexicon, each output of the first level of a lexicon and each module description have one. The console completion shows it after a name, as the palette shows the about of a command, and the search matches its words. The build writes the about sentence of a module as the first sentence of its documentation.

The design: `src/md/features/lexicon_metadata.md`, "The fields of a lexicon".

Do not use: summary, short description, tagline (for this).

### Output description

An output description is the record that `described(value, { … })` puts beside a value of a lexicon: its about sentence, its license, its subjects, its keywords and the other fields that say what the output is.

The value stays itself for every use, and no hash covers the description, so a correction of a sentence rebuilds nothing. A parent that re-exports an output keeps its description. Each output of the first level of a lexicon has one. The lexicon of modus gives each module recipe the description from its `module.lex`.

The design: `src/md/features/lexicon_metadata.md`, "The description of an output".

Do not use: output metadata, meta, annotation.

### Subject

A subject is a member of the closed set `Subject` that says what a module, an output or a lexicon is about: graphics, text, network, storage, security, processes, memory, time, sound, input, faults or kernel.

A module file holds its subjects as 16 bits, and the manual filters on them; the search gives a subject a higher rank than a keyword. A new subject is a member that a release adds. The code names the set `module.Subjects` and the field of the header `subjects`. It is not a keyword, which is a free word, and not a module tag, which is part of a hash.

The design: `src/md/features/lexicon_metadata.md`, "Subjects and keywords".

Do not use: tag (for this), category (for this), topic.

### Keyword

A keyword is a free word of lower-case ASCII letters and digits, with `_` between two of them, that a lexicon, an output or a module gives for the search.

It names what the closed set of the subjects cannot name, such as `compression`. A keyword that is the name of a subject is refused, so a word is in one of the two fields only. The search matches it with a rank under a subject and over a word of the about sentence.

The design: `src/md/features/lexicon_metadata.md`, "Subjects and keywords".

Do not use: tag (for this), label.

### Source provenance

The source provenance is whether an input of a lexicon is source or a binary: a member of `Source_Provenance`, `.Source`, `.Native_Code`, `.Firmware` or `.Bytecode`.

`github_release` and `archive` state it, and `github` and `git` give `.Source`. The provenance of an output is computed: the set over the inputs that its recipes reach, with the name and the size of each binary input. So each module of modus shows one binary input, the toolchain seed, until tier 2 of the bootstrap replaces it.

The design: `src/md/features/lexicon_metadata.md`, "Source provenance".

Do not use: binary flag, source kind.

### Builder

A builder is a module that exports `build`, with a fixed contract, and writes the output of a recipe into its store "out".

The service `recipes` starts it as a call host, in a sandbox: its inputs as clones in a store with Read only, an empty store "out", no network, no root ring, a random seed equal to the recipe hash, and no date page. `build` takes the input rows and the argument bytes, and gives 1 or an error record; the service computes the output hash over the store "out". It is a plain module: a native compiler, the guest builder, or a small module of a developer. It is not a daemon that builds for others.

The design: `src/md/features/recipes.md`.

Do not use: build daemon, build server, toolchain.

### Inputs tree builder

The inputs tree builder is the one builder that runs no module: its output is one tree whose entries are the inputs of its recipe, each under its name.

Its builder hash is a BLAKE3 key of a fixed context, not the hash of a module. The recipes service builds it itself, as its output depends on the input table only: no code of a caller runs, so it needs no sandbox. It takes no argument and gives a Tree only. It joins the outputs of several recipes into one tree. It is not a fetcher: it reads no network and copies no byte of its inputs.

The design: `src/md/features/recipes.md`, "The inputs tree builder".

Do not use: symlink join, union builder.

### Guest builder

The guest builder is the builder that runs an existing tool of Linux in a guest, with its inputs as a read-only disk and its output as a blank disk.

Its Linux is an object by hash that the recipe names. The command of its argument record, such as `run = ["cargo", "build", "--release", "--offline"]`, goes into the guest, a foreign system, so no text passes between two processes of modus. It builds with any existing compiler at once. It is not a layer of Linux in the system.

The design: `src/md/features/recipes.md`.

Do not use: container build, chroot.

### Fetcher

The fetcher is the one builder with the network: it fetches an address and writes an output whose hash the recipe gives in advance.

Its network grant names the host of the address only. An output with another hash is refused and discarded, so its realisation needs no signature: each machine checks the output against its recipe. `git_fetch` fetches a git repository at one commit and writes its tree as a tree of modus. It is not a download into a shared folder.

The design: `src/md/features/recipes.md`.

Do not use: downloader, fixed-output derivation.

### Substitution policy

The substitution policy is the typed record `Substitution` of a plan that says where a realisation can come from: its sources, its trusted signers and its mode.

For each recipe, a machine uses its own realisation, else a realisation that a source gives and a trusted signer signed, else a build in the sandbox. The modes are `Prefer_Cache`, `Build_Only`, `Cache_Only` and `Verify`. Each principal has its own, in its plan; the named argument `recipes.build(kernel, substitution = {…})` changes it for one build.

The design: `src/md/features/recipes.md`, "The substitution policy".

Do not use: substituters, nix.conf, cache configuration.

### Object cache

An object cache is a source of objects by hash, of realisations and of release pointers, reached by the cache protocol.

An object cache needs no trust: an object checks itself against its hash, and a realisation or a release pointer against its signer. A mirror, a peer of the local network, a removable disk and another machine of modus are object caches. A browser machine reads a blob or a realisation of an object cache over HTTPS, at one path for each hash, with the `fetch()` of its page and no relay. It is not the build record of the tool.

The design: `src/md/features/recipes.md`, "The object cache and its protocol", `src/md/infrastructure/public_object_cache.md`, and `src/md/features/browser_machine.md`, "The object cache of the page".

Do not use: binary cache, substituter, package repository.

### Object frame

An object frame is one part of 1 MiB of an object, as the cache protocol carries it, checked alone against the hash of the whole object.

Frame k holds bytes from k × 1 MiB; the last frame holds the rest, and the empty blob is one frame of 0 bytes. Each frame is a BLAKE3 tree node whose proof of sibling chaining values joins it to the blob hash. A reader checks each frame before keeping it, holding one frame in memory for any blob size. A tree is always one frame. It is not a 1 KiB BLAKE3 chunk, and not a wire frame.

The design: `src/md/features/recipes.md`, "Objects of any size".

Do not use: chunk, block, piece, segment.

### Outboard

An outboard is the file of the chaining values of the tree of frames of a blob, which an object cache keeps beside the blob to give the proof of each frame.

It holds the two child chaining values of each parent in the frame tree, 64 bytes each, in pre-order: (n − 1) × 64 bytes for n frames, none for one frame. One proof holds one entry per level, so getting one frame reads no other part of the blob. The server builds it during a put or in 16-frame steps while answering `Busy`. An outboard is not trusted: each served frame is checked against the blob hash.

The design: `src/md/features/recipes.md`, "Objects of any size".

Do not use: index, hash tree file, sidecar.

### Distributed build

A distributed build realises a graph of recipes across the paired machines of a principal: caches that give realisations, and builders that build a recipe that they receive.

The scheduler gives each ready recipe to a paired builder and checks each signer, signature, and output hash. If a builder's link breaks, its recipe moves to the next builder or this machine. In `Verify` mode, two machines build each recipe and differing hashes fail with `Determinism_Mismatch`. It is not a public build daemon: each machine is paired and authorized by its plan.

The design: `src/md/features/recipes.md`, "Builds across paired machines".

Do not use: build farm, remote builder (alone), distributed cache.

### Bootstrap seed

The bootstrap seed is the one object of the chain of the bootstrap that no recipe made: a program small enough that a reader checks it byte by byte.

In modus, it is the module `hex0`, 619 bytes: a pure function that reads commented hexadecimal text in lent memory and writes bytes, with the header and the tables of a module file around 141 bytes of code. Its source is `src/bootstrap/hex0/hex0.hex0`, and given that source it gives its own bytes. It is the trust root of the system. Each stage after it is the output of a recipe of the stage builder whose stage is the stage before. It is not the random seed of a process.

The design: `src/md/features/bootstrap.md`.

Do not use: seed (for this), bootstrap binary, trusted compiler.

### Stage builder

The stage builder is the builder of the recipes that run one stage of the bootstrap chain: a module whose one export reads a text, uses a lent work buffer, and appends an output.

A recipe of the stage builder names the stage module as its input `stage`, and its other inputs, joined in name order, are the text. The service `recipes` runs the module in a call host with no grant and no clock, lends a zeroed work buffer, and keeps the output as one blob. Its builder hash is a context key. Example: `hex0` on `hex0.hex0` gives `hex0`.

The design: `src/md/features/bootstrap.md`, "The stage form".

Do not use: stage runner, stage0 builder.

### Toolchain seed

The toolchain seed is the one input of the lexicon of modus that no recipe of modus makes: the compilers and the guest image of the build, in one archive pinned by its tree hash.

It holds the Odin fork, LLVM, clang, and the kernel and the initial archive of the guest, as the flake builds them. Each module recipe takes it. Its pin moves when the toolchain changes, never at a release, and the check `toolchain` of the flake refuses a build whose toolchain does not give the pin. It is the end of tier 1 of the bootstrap; the native chain replaces it with the native compiler from the bootstrap seed. It is not the bootstrap seed, which a reader checks byte by byte.

The design: `src/md/features/lexicon_inputs.md`, "The lexicon of modus".

Do not use: bootstrap tools, stdenv, seed (for this).

### Self-hosting

Self-hosting is the check that a program builds its own source to the same bytes as the release before it built that source.

The tool of release N − 1 builds the source of release N, which gives N₁; N₁ builds the same source, which gives N₂. The check is the equality of their hashes. It proves that the steps of the program are a function of its source, not of the program that ran them. It does not prove the compiler: the bootstrap from the seed does. The C compiler has its own check: `chibicc` built by clang builds stage 1, stage 1 builds stage 2, and the two modules have one hash.

The design: `src/md/features/bootstrap.md`.

Do not use: stage comparison, triple test.

### Native compiler

The native compiler is the compiler of the Odin that the sources of `src` use, written in C, which the chain of the bootstrap builds from the bootstrap seed.

It compiles each module of `src` and the `base:` packages that they import into the assembly text of modus, which `assemble` reads, with no LLVM and no C++. `chibicc` builds it in the chain and clang builds it on the host, and the two give the same image of modus. It is not the Odin fork of the flake, which stays the compiler of the tool and of the outside modules, and the optimised build.

The design: `src/md/features/bootstrap.md`, "The last mile: LLVM blocks everything".

Do not use: bootstrap compiler, Odin backend, second compiler.

### Stage assembler

The stage assembler is a small assembler of the assembly text of modus, written in C, that the chain of the bootstrap uses before `assemble` exists.

`assemble` is an Odin module, so the native compiler must build it first. The stage assembler writes the modules of the C stage, then `assemble` replaces it, and the check gives each text to both and refuses a different byte. It is not a second writer of the module format for the system: no program of a boot image uses it.

The design: `src/md/features/bootstrap.md`, "The native chain".

Do not use: first assembler, bootstrap assembler.

### Diverse double compilation

Diverse double compilation is the check that the source of a compiler, built by two compilers of different origin, gives two compilers whose outputs are equal byte for byte.

It is the method of David A. Wheeler against a compiler that plants code in its own successor. In modus, `chibicc` built by clang and `chibicc` built by `mescc` give the same stage 1, and the native compiler built by clang and the native compiler built by the `chibicc` of the chain give the same image of modus. A planted compiler then has to falsify two lineages that share no code, in the same way.

The design: `src/md/features/bootstrap.md`, "The checks".

Do not use: DDC (in a text), double build, cross-check.

### Turn

A turn is the unit of each angle in the system: 1 is a whole circle, 0.25 a right angle.

An angle in code is a value in turns, and its type or its name says so: `angle_turns`, `phase_turns`. The trigonometric routines of the system, `modus:trigonometry`, take turns. A quarter, a half and an eighth of a turn are exact in binary, and the code holds no π. A derivative of a function of an angle in turns gains a factor of 2π: code that takes a formula of calculus from a book must add it. It is not a stint, the time of a thread on a processor.

The design: `src/md/data/angles_in_turns.md`.

Do not use: radian, degree (for an angle in code).

### Inline capacity

An inline capacity is a fast path sized for the common case, with a slower path past it that goes on with no refusal.

It holds the common amount in place (in a thread, record, or fixed table) and moves to a slower tier past it: an arena, a growing structure, or the disk. Its size comes from measured use. Tests cross each tier, and each move is counted. Example: a thread holds 64 wait words in place; past them, its wait room in the process budget holds the rest. It is not a limit: no call is refused when the inline place fills.

The rule: `AGENTS.md`, "Work".

Do not use: small buffer, fixed capacity, cap (for this).

# Modus Linuxulator

## Purpose

Many command-line programs, compilers, and build tools ship as static or position-independent x86-64 Linux ELF64 binaries. Booting a full Linux kernel inside a virtual machine ([linux_shell.md](linux_shell.md)) is the right mechanism when a workload needs Linux drivers, namespaces, or kernel subsystems, but it carries kernel boot latency, dedicated guest RAM, and a separate guest filesystem.

The Modus Linuxulator runs unmodified user-space x86-64 Linux ELF64 binaries directly inside a Modus process with no virtual machine and no Linux kernel. It parses and loads the ELF64 image, builds a System V x86-64 initial stack with `argv`, `envp`, and `auxv`, executes instructions through the freestanding software processor (`modus:contract/software_machine`), and translates Linux `syscall` exits directly into Modus capabilities: mutable storage workspaces ([workspace_storage.md](workspace_storage.md)), terminal I/O, anonymous memory regions, pipes, clocks, and entropy.

## Constraints

- **Freestanding and zero-heap.** Both the contract package (`modus:contract/linux_elf`) and the runtime module (`src/modules/system/linuxulator`) run `"contextless"` with no dynamic allocator and no host operating system calls. Every descriptor table, pipe pool, memory-mapping table, and path buffer has a fixed compile-time capacity.
- **Parse, do not validate.** Raw ELF64 bytes cross one strict parser border (`elf64_parse`) and produce a validated `Elf64_Image`. Downstream loader and stack-builder code operates only on `Elf64_Image` and never re-checks headers, segment bounds, or alignment.
- **Make illegal states unrepresentable.** Every open file descriptor is a closed tagged union (`Fd_Slot`) where each variant holds only the fields valid for that descriptor kind. A closed slot holds no path, offset, or pipe index; a pipe read end cannot be written; a standard stream holds no seek offset.
- **Closed ABI borders.** Every Linux syscall number, seek `whence`, `arch_prctl` code, and `clock_gettime` clock identifier crosses an explicit `*_of_word` border into a closed enum. Unknown syscall numbers return `-ENOSYS` without reaching any handler.
- **Capability confinement.** Every Linux path resolves relative to the process's workspace root. Traversal segments (`..`) clamp at the root and never escape outside the workspace.
- **Exact Linux x86-64 ABI layouts.** `Linux_Stat` (144 bytes), `Linux_Utsname` (325 bytes), `Linux_Dirent64` header (19 bytes), `Linux_Pollfd` (8 bytes), `Linux_Rlimit` (16 bytes), `Linux_Sigaction` (32 bytes), `Linux_Timeval` (16 bytes), `Linux_Epoll_Event` (12 bytes packed), `Linux_Statfs` (120 bytes), and `Linux_Sysinfo` (112 bytes) match the x86-64 Linux kernel ABI with compile-time `#assert(size_of(...) == ...)` checks, and `sysv_stack_build` aligns `%rsp` to 16 bytes at `_start`.

## Chosen form

### Freestanding contract (`modus:contract/linux_elf`)

`src/library/modus/contract/linux_elf/` defines the pure ELF64 loader and Linux x86-64 syscall ABI contract:

- **`elf64.fm`**:
  - `elf64_parse` validates the 64-byte ELF header (`\x7fELF`, `ELFCLASS64`, `ELFDATA2LSB`, `EV_CURRENT`, `ET_EXEC` or `ET_DYN`, `EM_X86_64`, `e_ehsize == 64`, `e_phentsize == 56`) and every program header.
  - For each `PT_LOAD` segment, it enforces overflow-safe file and virtual address bounds, canonical user-space addresses, `p_filesz <= p_memsz`, power-of-two `p_align` with `p_vaddr % p_align == p_offset % p_align`, and non-overlapping 4 KiB page ranges across all loaded segments.
  - It parses optional `PT_INTERP`, `PT_TLS`, and `PT_PHDR` headers and verifies that `e_entry` lies inside an executable (`PF_X`) `PT_LOAD` segment.
  - `elf64_load_into_memory` maps each `PT_LOAD` segment through an orthogonal `Elf64_Memory_Ops` callback interface, copies `p_filesz` bytes, and zeroes the remaining `p_memsz - p_filesz` BSS tail and page padding.
  - `elf64_load_with_interpreter` loads a main `ET_EXEC`/`ET_DYN` image and, when `PT_INTERP` is present, validates non-overlapping page ranges across both images, loads the interpreter at `interp_base`, and returns `Elf64_Load_With_Interp_Result` with the interpreter's entry RIP as `initial_pc`, the main entry for `AT_ENTRY`, and `interp_base` for `AT_BASE`.
  - `sysv_stack_build` writes `AT_RANDOM` bytes, `AT_EXECFN`, `envp` strings, `argv` strings, `argc`, pointer arrays, and the full auxiliary vector (`AT_PHDR`, `AT_PHENT`, `AT_PHNUM`, `AT_PAGESZ = 4096`, `AT_BASE`, `AT_ENTRY`, `AT_UID`, `AT_EUID`, `AT_GID`, `AT_EGID`, `AT_CLKTCK = 100`, `AT_SECURE = 0`, `AT_RANDOM`, `AT_EXECFN`, `AT_NULL`) with 16-byte `%rsp` alignment.
- **`syscall_abi.fm`**:
  - `Linux_Syscall :: enum u64` and `linux_syscall_of_word` covering the real-world Linux x86-64 CLI/musl/C syscall surface (file I/O, `*at` directory ops, `stat`/`statfs`/`statx`, `getdents64`, `poll`/`ppoll`/`epoll_*`, `mmap`/`mremap`/`madvise`/`brk`, signals, sockets, `clone`/`fork`/`vfork`/`execve`/`wait4`, `fcntl`, `futex`, `prctl`/`arch_prctl`, `prlimit64`/`sysinfo`, clocks, and `getrandom`).
  - `Linux_Errno :: enum i64` with typed negative Linux error codes, plus x86-64 ABI flag constants (`O_*`, `F_*`, `FD_CLOEXEC`, `AT_*`, `MAP_*`, `PROT_*`, `MREMAP_*`, `POLL*`, `EPOLL_*`, `FUTEX_*`, `CLONE_*`, `SIG_*`, `SA_*`, `RLIMIT_*`, `DT_*`, `S_IF*`).
  - Exact x86-64 ABI structs with `#assert(size_of(...) == ...)`: `Linux_Utsname` (325), `Linux_Stat` (144), `Linux_Iovec` (16), `Linux_Timespec` (16), `Linux_Timeval` (16), `Linux_Dirent64` (19), `Linux_Pollfd` (8), `Linux_Rlimit` (16), `Linux_Sigaction` (32), `Linux_Epoll_Event` (12), `Linux_Statfs` (120), and `Linux_Sysinfo` (112).

### Linuxulator module (`src/modules/system/linuxulator/`)

- **`fd_table.fm`**:
  - `Fd_Slot :: union #no_nil` with variants `Fd_Closed`, `Fd_Std_In`, `Fd_Std_Out`, `Fd_Std_Err`, `Fd_Workspace_File`, `Fd_Pipe_Read`, and `Fd_Pipe_Write`.
  - `Fd_Table` (capacity 64, plan value for bounded per-process descriptors) initialized with `0 = Std_In`, `1 = Std_Out`, `2 = Std_Err`, and `Pipe_Pool` (16 pipes of 4096 bytes each, matching POSIX `PIPE_BUF`) with reference counts updated by `dup`, `dup2`, and `close`.
- **`runtime.fm`**:
  - `Linuxulator_Runtime` dispatches `linuxulator_syscall(rt, num, a1..a6) -> i64` across file I/O (`read`, `write`, `writev`, `openat`, `close`, `fstat`, `lseek`), directories (`getcwd`, `chdir`, `mkdirat`, `unlinkat`), pipes and descriptors (`pipe`, `pipe2`, `dup`, `dup2`), memory (`brk`, `mmap` anonymous, `munmap`, `mprotect`), process metadata (`getpid`, `uname`, `ioctl`, `arch_prctl`, `set_tid_address`, `clock_gettime`, `getrandom`), and termination (`exit`, `exit_group`).
  - Orthogonal callback interfaces (`Guest_Memory_Ops`, `Console_Io_Ops`, `Workspace_Fs_Ops`, `Clock_Ops`) separate syscall semantics from the backing memory, terminal, storage, and clock transports.
  - A bounded freestanding `Memory_Workspace_Fs` provides a self-contained mutable workspace implementation when no external storage callback is attached and for deterministic host testing.
- **`main.fm`**:
  - Modus process entry point that opens the granted `terminal` and `storage` handles, loads the `"program"` ELF64 object from the private store, runs it via `software_machine.processor_run` with `Step_Outcome.Syscall` routed into `linuxulator_syscall`, and streams `stdout` and `stderr` to the terminal.

## Refused forms

- **Parallel arrays of FD flags, offsets, and pipe indices.** Separate arrays indexed by raw integer FD allow a closed or standard descriptor to carry stale offsets or mismatched pipe state. A tagged union (`Fd_Slot`) enforces invariants at compile time.
- **Validating ELF headers in place during loading.** Interleaving header checks with memory writes risks partial loads on malformed input and forces callers to trust raw byte slices. Parsing into `Elf64_Image` first ensures all invariants hold before a single byte is mapped.
- **Dispatching raw `u64` syscall numbers with a default fallthrough.** Converting once at `linux_syscall_of_word` keeps the dispatcher switch exhaustive so missing handlers are caught by the compiler.
- **Coupling ELF loading directly to `software_machine` page tables.** Passing `Elf64_Memory_Ops` keeps `modus:contract/linux_elf` reusable across software-MMU execution, native Modus memory objects, and unit tests.
- **Using the full Linux VM for single static tools.** The AMD SVM guest ([linux_shell.md](linux_shell.md)) remains available for full-kernel workloads, while Linuxulator serves lightweight user-space binaries with direct Modus workspace integration.

## Subtle points and hazards

- **x86-64 `struct stat` layout.** Unlike 32-bit x86, x86-64 places `st_nlink` (`u64`) before `st_mode` (`u32`) and includes a 4-byte padding word after `st_gid` before `st_rdev`. The compile-time assertion `#assert(size_of(Linux_Stat) == 144)` guards against layout drift.
- **ELF `p_align` edge cases.** The ELF specification allows `p_align` of `0` or `1` to mean no alignment constraint. Any value greater than `1` must be a power of two and must satisfy `p_vaddr % p_align == p_offset % p_align`.
- **Overlapping segments at page granularity.** Two `PT_LOAD` segments whose raw `[vaddr, vaddr + memsz)` ranges are disjoint can still share a 4 KiB page. Overlap detection therefore compares page-aligned `[page_start, page_end)` intervals.
- **Linux `brk` failure semantics.** On Linux, an invalid or out-of-range `brk(addr)` does not return a negative errno; it returns the unchanged current program break.
- **x86-64 `struct epoll_event` packing.** On x86-64 only, `struct epoll_event` is `#packed` (12 bytes: `u32 events` at offset 0, `u64 data` at offset 4) rather than 16-byte aligned. `#assert(size_of(Linux_Epoll_Event) == 12)` enforces this layout.
- **Interpreter (`PT_INTERP`) non-overlap and `AT_BASE`.** When loading a dynamic executable with an interpreter, both images share one address space. `elf64_load_with_interpreter` checks cross-image 4 KiB page-range disjointness before mapping either image, passes the interpreter's load bias as `AT_BASE`, keeps the main binary's entry in `AT_ENTRY`, and starts execution at the interpreter's entry RIP.
- **System V `_start` stack alignment.** Linux enters `_start` with `%rsp` aligned to 16 bytes pointing directly at `argc` (not offset by 8 as after a `call` instruction). `sysv_stack_build` aligns the final `%rsp` to 16 bytes before writing `argc`.

## State

Built: freestanding contract `modus:contract/linux_elf` (`elf64.fm`, `syscall_abi.fm`, `linux_elf_test.fm`) with full `PT_INTERP` dual-image loading, complete System V auxiliary vector, 107-syscall x86-64 ABI table, and exact kernel ABI structs; and system module `src/modules/system/linuxulator/` (`module.lex`, `fd_table.fm`, `runtime.fm`, `main.fm`, `linuxulator_test.fm`).

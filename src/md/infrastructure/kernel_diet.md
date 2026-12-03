# Kernel Diet: a smaller kernel with opt-in user-space libraries

`src/modulus` currently holds ~32.8k lines and 37 kernel operations. Several facilities inside the kernel do not need kernel privilege and enlarge both the trusted computing base and the surface that later memory work (such as 2 MiB pages) must maintain. This design moves five subsystems out of `src/modulus` into opt-in user-space services and `modus:*` libraries, bringing `modulus` under ~18k lines and at most 32 kernel operations.

## Purpose

- **Shrink the trusted computing base.** Code that formats text, tracks module tables, records execution logs, or switches scheduling policies does not need ring 0.
- **Keep every mechanism opt-in.** Processes that do not use structured logging, record-and-replay, or diagnostic formatting pay zero memory and zero kernel complexity.
- **Unblock 2 MiB pages cleanly.** Removing ad-hoc kernel inspection and recording hooks from page mapping paths reduces the invariants that huge-page support must preserve.

## Subsystems moving out of `src/modulus`

1. **Structured logging (`Log`, `Log_Read`, `Log_Fact`, color `Value_Run`s, and UTF-8 filtering in `src/modulus/serial.odin`).**
   - Keep only raw emergency panic/boot serial output in the kernel.
   - Move structured log rings, fact encoding, color runs, and UTF-8 filtering into a dedicated user-space log service and an opt-in `modus:*` logging library.
2. **Deterministic record-and-replay (former kernel recorder and `replay_filter`).**
   - Move history management, checkpoint orchestration, and replay filtering out of the kernel core into an opt-in user-space recorder service over minimal debug/trap primitives.
3. **Kernel-side module-list tracking (`Process_Module`).**
   - The root service and starters already know which module bytes and mappings they placed in a process. Remove kernel-maintained module metadata tables and serve module inspection from user space.
4. **Diagnostic formatting (`src/modulus/diagnose.odin`, former kernel event rings).**
   - The kernel emits compact typed fault/event records only. Human-readable diagnostic formatting moves into user-space tools and libraries.
5. **Extra scheduling strategies (`Strategy_Set`).**
   - Keep EEVDF as the one kernel scheduler and remove alternate scheduling strategy machinery and switches.

## Target bounds

- `src/modulus` under ~18k lines of Odin.
- At most 32 kernel operations in `src/library/modus/contract/operation`.
- Every removed kernel feature continues to work as an opt-in user-space library or service with no loss of machine-test coverage.

## Refused forms

- **Feature flags that leave dead code inside `src/modulus`.** Code that moves to user space is deleted from the kernel.
- **Compatibility shims keeping removed syscalls alive.** Before 1.0, callers migrate directly to the user-space service and library contracts.

## State

Implemented across three commits:

- **Kernel operations**: reduced from 37 to **32** (meeting the <= 32 target in `docs/PROPERTIES.md`):
  - Removed `Strategy_Set` (kept EEVDF as the sole scheduler).
  - Removed `Events_Set` (and `kernel_events` ring machinery).
  - Folded `Fault_Answer` into `Fault_Handler_Set` (`Fault_Handler_Action.Answer`).
  - Removed `Process_Module` and `Inspect_Kind.Modules` (module metadata stays in user space).
  - Removed `Log_Read` and per-process kernel `own_log_*` rings (`log` service filters the global log ring by process slot and serial).
- **Kernel code size (`src/modulus` non-test `.odin`)**: reduced from **32,798 lines** (26,486 top-level + 6,312 subpackages) to **25,438 lines** (19,816 top-level + 5,622 subpackages), a net reduction of **7,360 lines**:
  - Deleted kernel deterministic record-and-replay (`record_replay.odin` and `replay_filter`).
  - Replaced post-hoc lock-reacquiring error forensics in `src/modulus/diagnose.odin` (~1,880 lines) with compact typed `Error_Record` emission and stack-trace capture (~96 lines).
  - Slimmed `src/modulus/serial.odin` (~1,220 lines -> ~760 lines) by removing `Value_Run` color-run handling, kernel UTF-8 rewriting, serial micro-benchmarking, idle-drain windows, and per-process own-log rings while keeping minimal `Log` / `Log_Fact` and early-boot/panic serial output.
  - Counted kernel edges (`kernel_edge_counters`) fell from 9,061 to 8,640.

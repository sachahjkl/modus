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
2. **Deterministic record-and-replay (`src/modulus/record_replay.odin` and `replay_filter`).**
   - Move history management, checkpoint orchestration, and replay filtering out of the kernel core into an opt-in user-space recorder service over minimal debug/trap primitives.
3. **Kernel-side module-list tracking (`Process_Module`).**
   - The root service and starters already know which module bytes and mappings they placed in a process. Remove kernel-maintained module metadata tables and serve module inspection from user space.
4. **Diagnostic formatting (`src/modulus/diagnose.odin`, `src/modulus/events.odin`).**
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

Planned. Nothing of the extraction has started yet.

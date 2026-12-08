# Structured kernel boot log

## Purpose

The kernel writes a sectioned boot report on the serial port and into the kernel log ring during startup. A reader scans hardware, isolation, and service readiness in aligned `key  value` blocks without a repeated `kernel:` prefix on every line.

## Constraints

- The kernel is freestanding: `"contextless"`, no allocator, no `fmt`, and a bounded stack buffer per line.
- Narrow serial consoles and browser log panes wrap long unstructured lines awkwardly; each row must stay concise and aligned.
- Existing machine tests, the browser machine stage tracker (`browser_machine_host.js`), and site measurement parsers expect the exact stage markers `kernel: ok` and `kernel: boot: <stage>: <us> us`. Those lines must stay unchanged.
- Every boot report line still flows through `log_with_level`, so both the in-memory log ring and the serial port receive the same records.

## Chosen form

`src/modulus/boot_log.fm` defines:

- `Boot_Log_Section`: closed enum (`Header`, `Hardware`, `Isolation`, `Services`, `Notice`).
- `Boot_Log_Status`: closed enum (`Ok`, `Off`, `Warn`, `Err`), mapping `.Warn` to `op.Log_Level.Warning`, `.Err` to `op.Log_Level.Error`, and `.Ok`/`.Off` to `op.Log_Level.Info`.
- `Boot_Log_Record`: a compact typed record (`section`, `status`, `key`, `value`) for callers that construct a single row.
- `boot_log_header(version, arch)`: emits the banner `MODUS <version> (<arch>)` and resets the active section state.
- `boot_log_row(section, status, key, parts)`: emits the uppercase section heading (`HARDWARE`, `ISOLATION`, `SERVICES`) once when the active section changes, then formats an indented, column-aligned row `  <key>  <value>` (padded to 12 bytes, with `off: ` or `[warn]`/`[err]` markers only when needed) into a bounded stack buffer and passes it to `log_with_level`.
- `boot_log_notice(status, parts)`: emits a standalone warning or error line without changing the active section.

Boot summaries in `src/modulus/main.fm`, `src/modulus/stolen_time.fm`, `src/modulus/extended_state.fm`, `src/modulus/guest.fm`, and `src/modulus/iommu.fm` call `boot_log_row` under `.Hardware` and `.Isolation`. The kernel keeps `kernel: ok` and `kernel: boot: <stage>: <us> us` verbatim after the hardware and isolation sections so every automated stage detector continues to match.

## Refused forms

- **Repeating `kernel:` on every boot summary line.** Adds visual noise and consumes 8 columns on narrow panes without adding information during early boot.
- **Replacing `kernel: ok` or `kernel: boot: ...` markers.** Breaks `browser_machine_host.js`, `modustool browser-machine`, `modustool boot-volume`, and `measure_record.fm` without improving readability.
- **Buffering the whole boot report before printing.** A crash during hardware initialization would hide every line before the fault; streaming each section heading and row immediately preserves crash diagnostics.
- **ANSI escape codes or box-drawing borders in the kernel.** Serial logs are captured as plain UTF-8 text in tests and the log ring; plain ASCII headings and two-space indentation stay clean everywhere.

## Subtle points and hazards

- Early boot runs on processor 0 before other processors start, so the active section tracker (`boot_log_section`, `boot_log_section_open`) has a single writer during startup.
- Rows that exceed the stack buffer are truncated through `cut_mark.apply`, never silently dropped.
- `boot_log.fm` selects the architecture label (`x86-64` or `wasm64p32`) at compile time via `base:target` so both the native kernel and the browser machine kernel compile from the same file.

## State

Built for `main.fm`, `stolen_time.fm`, `extended_state.fm`, `guest.fm`, and `iommu.fm`.

# The trace of the compiler

Status: **Decided on 2026-12-10 (the owner: what the command line shows is a trace of the compiler, not a part of the command line); steps 1 to 3 implemented.** It replaces the events of [../features/command_line.md](../features/command_line.md), "Steps 3 and 4 as built", and the zones of `std:devenv/trace`.

## Purpose

- **The compiler says what it does while it does it.** A build starts; a phase runs; a file loads; a procedure is checked, lowered, optimized, generated; a diagnostic is found; a test file ends.
- **Each of these facts serves several readers.** A person at a terminal, a pipe, a tool that reads JSON lines, a Perfetto timeline, the language provider, the tests of the compiler and `formula measure` read the same facts.
- **One trace, many sinks.** Each reader is a sink of the trace. No reader decides what the compiler records, and no reader holds its own copy of the facts.

## Command errors and catalogs

Validation returns the failing option or owner to the command. It never writes a stream.
The command records a command error, a rule or an error catalog entry. These events can precede
the build span. A caller without a sink gets the exit status without process output.
The display uses the command-line message roles and the terminal theme. Catalog rows belong
to standard output even on a terminal. Their capabilities come from that stream, not from the
live progress region on standard error. JSON uses one object per event.
The generated analyzer driver only supplies packs. Combine them after the driver installs
the display so registry failures follow the same route as validation failures.
Capture the child compiler's diagnostics when it builds the driver. Attach them to the
failure so a JSON client never receives a second, unstructured error stream.

An artifact is the requested data: a completion script, a source preview, an IR dump or a
protocol document. Send its bytes to the artifact reader without annotations or escape codes.
An embedded caller can subscribe to artifacts independently of diagnostics. The CLI must not
interleave progress with these bytes. A failure before an artifact exists still needs a diagnostic.
The bootstrap installs a small text sink because the seed cannot compile the terminal widgets.
Missing subscriptions never give permission to write to the process streams.

Artifacts, catalogs and JSON share the display's standard output writer.
Use the system write operation directly on Windows. The general file writer also
links operations for reading, seeking and flushing files into output-only programs.
The writer retries a partial write while it makes progress. After a write failure, the display stops writing to this writer.
If the command returns zero and the display could not write its output, the driver returns 1.
The driver preserves a nonzero command status. Commands and other trace sinks keep their own status.

The backend records optimization explanations where it merges worker results. Preserve this
order across worker counts. Cache eligibility depends on the request, not the presence of a sink.
The upgrade command publishes progress and results. The display owns the region and its cursor.
When a progress bar shows one unit for two byte counts, the total selects the unit for both.
Use the driver's color policy for every frame. A JSON pipe always contains undecorated records.
The project check guards this boundary at the call sites, including the legacy wrappers.

## Before steps 1 and 2

- **Two systems record the same facts.**
  - `src/events` holds records shaped for the reporters: `Measure_Row`, and a diagnostic that keeps the text already written for a person.
  - `std:devenv/trace` holds the timeline zones that `formula measure --trace` writes as Chrome Trace JSON, with the generation of each procedure.
- **Names follow the first reader.** `tests/command_line_events.fm` tests the events, not the command line.

## Decisions

- **A record is a fact, not a display.**
  - A span (a build, a phase, a file, a procedure, a test file) has a start, an end, a kind, and fields: counts, sizes, a path, a mode.
  - An event is an instant with its fields: a diagnostic, an internal error, a counter that moves.
  - A record holds data, never text written for one reader. A diagnostic holds its place, its span, its message and its notes as parts; each sink writes them its own way.
- **`std:trace`** holds the records, the clock and the interface of a sink, freestanding. `std:trace/chrome` writes Chrome Trace JSON; it replaces the writer of `std:devenv/trace`, which goes.
- **`src/trace/`** (the future `formula:trace`) holds the kinds of spans and events of the compiler and their fields.
- **The sinks:**
  - the terminal reporter, the plain lines and the JSON lines of `--format json`;
  - the Chrome trace of `--trace`;
  - the language provider;
  - the recorder of the tests of the compiler;
  - `formula measure`, which sums the spans into its table.
- **A sink names the kinds that it reads.** The compiler records the spans of each procedure only when a sink reads them (`measure`, `--trace`), so a build pays for no other kind. A kind that no sink reads costs one test of a mask.
- **The workers never wait.** Each worker records into its own buffer, a counter is an atomic that a sink reads when it draws, and the records that a result depends on (the diagnostics) come in the order of the source for any count of threads.
- **A name says what a thing is, not who reads it first:** `trace`, `span`, `event`, `sink`. `command_line` names only the parser of `argv` (`std:command_line`) and the commands that use it.
- Refused: **a stream for each reader**, as today. Two copies of the same facts drift apart.
- Refused: **text in the records.** A record that holds the line printed for a person cannot serve JSON, Perfetto or the language provider.

## Steps 1 and 2 as built

Decided on 2026-12-10 while building steps 1 and 2.

- **`std:trace` is small and freestanding.** A `Record` is a phase (`Begin`, `End`, `Complete`, `Instant`), a kind (a `u8` that the program defines), a thread, a start, a duration and a pointer to the fields of its kind, valid while a sink reads it. An `End` carries the whole span, its start and its duration, so a sink that reads only ends needs no state. A `Sink` names its kinds in one `u64`; `Trace` holds up to 8 sinks, the union of their kinds and the clock that the program gives (`cycle_clock` needs no system). `trace_reads` is the one test that a kind which no sink reads costs. `std:trace/chrome` is a sink: an end or a complete span becomes `"ph":"X"`, an event `"ph":"i"`, with the bytes of the writer of `std:devenv/trace` (the timestamps from an origin, in microseconds, the duration of a span below 0 written as 0); the program names its kinds with a procedure.
- **The compiler trace** lives in `src/trace`. The module defines the event fields and exports the operations of `std:trace`. The bootstrap seed compiles it.
- **A record is a fact.** Diagnostics keep source locations and notes. Internal errors identify the procedure, the refused construct and the command that reduces the case. Each sink reads the same facts. The bootstrap and the tests share the plain renderer in `src/trace/text.fm`.
- **A kind that costs work is gathered only when a sink reads it.** `Counter` (the atomics of a phase) and `Lines` (the lines of the program) only the terminal form reads, so a build in a pipe raises no counter and counts no line. `Check_Pass`, `Procedure` and `Procedure_Part` only the measure sink and the Chrome sink read, so a build allocates no slot for the span of a procedure.
- **The workers never wait.** The code generator writes the span of each procedure into the slot of that procedure, which has one writer; after the generation, the main thread records them in the order of the symbols, so the timeline is the same for any count of threads. A counter is an atomic that the terminal reads when it draws. The diagnostics come in the order of the check, which the checker keeps the same for any count of threads; sorting them by place would change the text of today.
- **The sinks are `src/sinks`**: the display (the terminal form, the plain lines and the JSON lines; with a writer, the recorder of the tests), the measure sink (it sums the phases and the parts of the procedures into the table of scene 7 and has the display draw it) and the Chrome sink of `--trace` (its timeline starts where the span of the measure starts). The driver composes them: the display for each command, the measure sink and the Chrome sink for `formula measure` only.
- **Names.** `src/events` is `src/trace`, `src/reporter` is `src/sinks`; `commands.Reporter` is `commands.Streams`, the trace of a command and the colors of the standard streams for what is no record; `tests/command_line_events.fm` is `tests/trace_plain_and_json.fm`, `tests/reporter_scenes.fm` is `tests/trace_display_scenes.fm`, `tests/command_line_report.fm` is `tests/report_reduction.fm`, `tests/stdlib_devenv_trace.fm` is `tests/stdlib_trace.fm`.
- Refused: **a buffer for each worker in `std:trace`** for the spans of the procedures. The slot of each procedure already has one writer and keeps the order of the symbols, which buffers of the workers would have to sort back.

## Step 3 as built

Decided on 2026-12-10, in night mode (the owner asked for no question until morning).

- **The language provider is a sink of the `Diagnostic` kind** (`lpf_diagnostic_receive` in `src/commands/lpf.fm`). After each check, `report_errors` records the diagnostics of the program into a trace of the provider, as each command records them into its own; the sink turns each into an input of the wire. The hook of the checker (`Program.diag_hook`) is gone: the checker records each diagnostic once, in `Program.diagnostics`, for every reader.
- **The provider gets the notes**, which the hook lost: with the hook, the checker recorded no diagnostic, so it computed no note (`program_notes_wanted`). Each note is a line of the detail of the diagnostic, ``help: did you mean `total_count`?  (declared at line 5)``, as the command line writes it with no indent. An editor shows the detail under the message.
- **The places are those of the hook.** A diagnostic of the document stands at its span (a span of 0 bytes gets 1); a diagnostic of another file goes to the document of that file, so the sink drops it; a fault of a whole file that the loader does not read (`line` 0) and an error with no file stand at the start of the document, the path before the message. The order is the order of the check, as before.
- **The sink is in `src/commands`, not in `src/sinks`.** `seed` compiles `src/bootstrap`, which links `formula:commands` ([bootstrap_seed.md](bootstrap_seed.md)), and `src/sinks` draws with `std:term`, which `seed` does not compile; `formula:commands` imports no sink.
- Refused: **the hook kept beside the trace** for the provider alone. It was a second path for the same facts, which lost the notes.

## Steps

1. **Done**: `std:trace` and `std:trace/chrome` from `std:devenv/trace`, which goes. `src/trace/` with the kinds of the compiler. The compiler records into it. The reporters, the JSON lines, the recorder, the Chrome writer and `measure` become sinks. The output of each sink stays the same, byte for byte (the scenes of [../features/recordings.md](../features/recordings.md), the JSON events, the Chrome file), except names that move.
2. **Done**: the names that follow a first reader go (`tests/command_line_events.fm` and any other).
3. **Done**: the language provider reads the trace for its diagnostics ("Step 3 as built").

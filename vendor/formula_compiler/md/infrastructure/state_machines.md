# The state machines of the compiler

## Purpose

The compiler has several state machines that its design implies and that no single function shows: the life of a unit, the phases of a workspace, the delivery of a wave, the windows of modification, a run of the interpreter, the life of the arenas. A fault of determinism hides in a transition that nobody wrote down. This file gives each machine as a table, so the code derives one enumeration and one transition procedure for each.

## The rule for each machine

- **One enumeration** holds the states, with explicit values.
- **One procedure** makes each transition: `unit_move(unit, to)`, `workspace_move(w, to)`. No other code writes the state.
- **The procedure checks the table.** A transition that the table does not hold is a fault of the compiler: it stops with the machine, the two states and the unit. The check stays in the release build of the compiler: it costs one load and one compare for each transition, and a transition is rare against the work of a phase.
- **The test**: the shuffled schedules of the determinism test ([../features/metaprogramming.md](../features/metaprogramming.md), "Determinism") run each machine through each order that the job system can give. Each run counts each transition taken; a transition of a table that no test takes is a gap of the tests.

## 1. The unit

A unit is a top-level declaration, or a polymorphic instance.

| State | Meaning |
|---|---|
| `Parsed` | Its tree exists |
| `Held` | Modification mode only: its `Parsed` wave waits for the build program |
| `Checking` | A thread typechecks it |
| `Waiting` | It needs a unit that is not `Typechecked`; its record holds that unit and its place in its own tree |
| `Typechecked` | Its type and the types of its nodes are known |
| `Delivered` | Modification mode: the build program read it in a `Typechecked` wave. Addition mode: at once after `Typechecked`, because the build program cannot change it |
| `Lowered` | Its SSA IR exists (procedures only) |
| `Generated` | Its machine code exists, before placement |
| `Failed` | A diagnostic names it |
| `Removed` | The modification mode removed it, in its `Parsed` window |

| From | To | When |
|---|---|---|
| `Parsed` | `Held` | Modification mode: the wave of `Parsed` closes |
| `Parsed`, `Held` | `Checking` | A thread takes it. From `Held`: after the build program returns |
| `Held` | `Removed` | `declaration_remove` |
| `Held` | `Parsed` | `declaration_replace`: the new tree, parsed again |
| `Checking` | `Waiting` | It reads a unit that is not `Typechecked` |
| `Waiting` | `Checking` | That unit is `Typechecked` |
| `Checking` | `Typechecked` | The end of its tree |
| `Typechecked` | `Delivered` | Modification mode: its `Typechecked` wave closes. Addition mode: at once |
| `Delivered` | `Checking` | `body_replace` in its own `Typechecked` wave: the new body is typechecked against the same type |
| `Delivered` | `Lowered` | On demand by a `#run`, or after `Typechecked_All` for each unit that an output reaches |
| `Lowered` | `Generated` | The phase of generation |
| `Checking`, `Waiting` | `Failed` | A fault in its tree, or a cycle of `Waiting` units when no thread has work |

- **`#run` executes a procedure in `Lowered` only.** `Lowered` comes after `Delivered`, so the build program saw the body before any execution. That is the guarantee of the modification mode.
- **A cycle** is found when the job system has no job left and units are `Waiting`. The diagnostic names the units of the cycle in the order of the stable key, not in the order of their waits.

## 2. The workspace

| State | Meaning |
|---|---|
| `Created` | `workspace_create` |
| `Configured` | Options and collections are set. `options_set` is refused after this state |
| `Parsing` | Files are read and parsed |
| `Typechecking` | Units are typechecked |
| `Typechecked_All` | No unit is left; the phase message is delivered |
| `Generating` | Units are lowered, optimised and generated |
| `Placing` | Each output is placed, and its `Output` message is delivered |
| `Complete` | `Complete` is delivered |
| `Failed` | A diagnostic stops the compile, at the end of the current phase |

| From | To | When |
|---|---|---|
| `Created` | `Configured` | The first `source_module_add` or `output_add` |
| `Configured` | `Parsing` | The build program reads its first message |
| `Parsing` | `Typechecking` | No file is left to parse |
| `Typechecking` | `Parsing` | Added text or code, or a new source module |
| `Typechecking` | `Typechecked_All` | No unit is left |
| `Typechecked_All` | `Parsing` | The build program added code during `Typechecked_All`. Bound: 16 rounds, an option |
| `Typechecked_All` | `Generating` | The build program added nothing. The layout of `Context` was closed at the first `Typechecked_All` |
| `Generating` | `Placing` | No unit is left to generate |
| `Placing` | `Complete` | Each output was delivered |
| Each state but `Complete` | `Failed` | The end of a phase with a diagnostic of the error level |

- **A diagnostic does not stop a phase at once.** The phase ends, so the compile gives all the diagnostics of that phase, in the order of the stable key, then stops.

## 3. The wave

| State | Meaning |
|---|---|
| `Open` | Units finish a step and join the wave |
| `Barrier` | No new unit starts the step; the threads finish the units that run |
| `Delivering` | The wave is sorted by the stable key; the build program reads it while the compiler waits |
| `Closed` | The build program asked for its next message. Its additions go to the next wave |

| From | To | When |
|---|---|---|
| `Open` | `Barrier` | The step has no more work, or the wave holds the count of units that the option gives |
| `Barrier` | `Delivering` | No thread runs a unit of the step |
| `Delivering` | `Closed` | The build program asks for its next message |
| `Closed` | `Open` | The next wave starts |

- **No interception, no wave.** A step whose message the build program does not intercept has no barrier inside the phase.

## 4. The windows of modification

For each declaration, in the modification mode ([../features/metaprogramming.md](../features/metaprogramming.md), "The modification mode"):

| State | What the build program can change |
|---|---|
| `Before` | Nothing: the declaration is not delivered yet |
| `Parsed_Open` | Everything; it can remove the declaration |
| `Between` | Nothing |
| `Typechecked_Open` | The body of a procedure and the attributes of the code |
| `Closed` | Nothing, for the rest of the compile |

The transitions follow the waves: `Before` to `Parsed_Open` when its `Parsed` wave is `Delivering`; to `Between` when that wave is `Closed`; to `Typechecked_Open` when its `Typechecked` wave is `Delivering`; to `Closed` when that wave is `Closed`. A change in any other state is refused.

## 5. A run of the interpreter

| State | Meaning |
|---|---|
| `Asked` | A `#run` or the build program needs a run |
| `Waiting` | A procedure that it calls is not `Lowered`; the unit of the `#run` is `Waiting` too |
| `Running` | The interpreter executes it |
| `Done` | Its value is copied out of its arena |
| `Faulted` | A checked access failed, or a call of a procedure that does not exist |
| `Spent` | It reached its bound of instructions |

| From | To | When |
|---|---|---|
| `Asked` | `Waiting` | A callee is not `Lowered` |
| `Asked`, `Waiting` | `Running` | Each callee that it can reach is `Lowered` |
| `Running` | `Waiting` | An indirect call reaches a procedure that is not `Lowered` |
| `Running` | `Done`, `Faulted`, `Spent` | The end of the run |

- **The build program is one run** that pauses at each message. Its pause is not a state of this machine: the build program waits in a call of the source module `compiler`, and the workspace machine moves on.

## 6. The arenas

| Arena | Lives until | Holds |
|---|---|---|
| Sources | `Complete` | The bytes of each file, generated files included |
| Interned names and types | `Complete` | The tables of interning |
| Trees | `Complete` | The flat trees: the build program and the debug facts read them to the end |
| Typecheck work | The end of each unit | The stack of work of a unit |
| IR | `Generated` of its unit | The SSA IR of one procedure, unless a `#run` can execute it again: then until `Typechecked_All` |
| Machine code | `Complete` | The bytes and relocations of each procedure, which each output copies |
| Interpreter | The end of its run | The memory of one run; the value is copied out before the reset |

- **A reset is a transition too.** An index into an arena after its reset is a fault. Under `-DFORMULA_SANITIZE` (`./build/formulatool sanitize`), `arena_reset` and `temp_end` poison the released byte range with AddressSanitizer, `arena_push` and `arena_push_uninitialized` unpoison the pushed range (including alignment padding), and `arena_destroy` unpoisons the touched range before `munmap`.

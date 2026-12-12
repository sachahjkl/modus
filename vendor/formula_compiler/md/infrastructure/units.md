# Units of the typecheck

The typecheck by units of [compiler_architecture.md](compiler_architecture.md), "Typecheck", and of [state_machines.md](state_machines.md), "The unit", from the checker of today: the problem that decides the form, the form, and the layers that lead to it, each one a compiler that works.

## The state of today

- **Bodies check speculatively on the jobs** ([compiler_architecture.md](compiler_architecture.md), "The parallel check of bodies"): a body that writes shared state fails and checks again on one thread.
- **The declarations of the files resolve on one thread**, in the order of the entities, each one resolving the ones it reads first. On the corpus: 61 to 92 ms, and the scopes of the files 35 to 51 ms.
- **A missing name is a wait in a workspace that gives messages**, and an error in a plain compile. A round checks only its new units and the units that it wakes ([../features/metaprogramming.md](../features/metaprogramming.md), "A missing name waits"; "The state of layer 3").

## The problem that decides the form

- **Numbers that the output shows.** A `typeid` is the index of its type + 1; the order of the procedures sets the layout of the code. A unit that makes a type, an entity, a constant or a procedure on a thread must not take its number from the schedule.
- **What a declaration writes.** To resolve `f :: proc(a: int) -> int {...}` builds the fields of its signature, interns its procedure type and registers its procedure. On a thread with the shared state frozen, each one fails a speculation: so the declarations need pending tables, not only the frozen state of the bodies.

## The form

- **The stable key of a unit** is the place of its declaration: the file, then the order of the declarations in the file (the order of `file_level`). Every join takes the units in the order of their keys.
- **Pending tables for each unit.** A unit makes its new types and fields in ranges of the arrays of the types that its thread owns, with an intern table of its own; it registers its procedures as pending. Its indices are real ones, so every reader works; they are marked as pending by their range.
- **The join of a wave**, in the order of the keys: each pending type is interned into the shared table (an equal shape takes the existing index), each pending procedure gets the next index, and the indices of the unit are rewritten in its facts: the types and conversions of its nodes, the types of its entities, its constants of types (`typeid`), the fields and elements of its pending types. The numbers then depend on the keys and on the waves, never on the threads.
- **A wave** runs every ready unit on the jobs, then joins. A unit that reads a declaration not resolved yet waits: it leaves nothing, and runs again in the next wave. Waves go on while one makes progress; what remains (a cycle, an error) checks on one thread, which writes its diagnostics in the order of the keys.
- **A unit that waits restarts from its start** when it runs again. Refused for now: a checker that yields in place, with its stack of work in the record of the unit. It is the form of the end, and it waits for a measure that shows the restarts above a tenth of the check.
- **A missing name is a wait**, not an error: the unit waits on the name. At `Typechecked_All` the build program can add the declaration; the units that wait on a name that now exists run again, and no other unit checks again. With no addition, the waits are the errors.

## The state of layer 1

- **Only structural types pend** (pointers, slices, arrays, `#simd`, `#soa`, bit sets, procedure and tuple types): their fields are never named by a node, so the join rewrites no field. A named type (a record, a union, an enumeration, a distinct type) still fails the speculation.
- **The ranges of the threads** are the upper half of the free types and of the free fields; a body that fails gives its room back, and its intern table is cleared for the next body. The joins leave the ranges dead before the check on one thread makes types.
- **The first field of a list** comes from `type_fields_next`: code that took `types->field_count` as the place of the next field (`results_type`, the procedure types) read the shared end while the fields went to the pending range, and the results of a compare and exchange lost their types.
- **The numbers are the ones of a check on one thread**: a body that passes made no type that an earlier body made, and the joins intern in the order of the procedures, so a corpus of bodies with types of their own gives the same bytes as before the layer.
- **Measure** (2026-12-05, 60,000 procedures that each make an array type of their own, load 57): the check on 16 threads 534 to 544 ms before, 265 to 390 ms after; the same output bytes at 1 and 16 threads, under a shuffled schedule, and as the compiler before.

## The measure of layer 2

- **Built and measured, then taken out** (2026-12-05). Each declaration of one name resolved on a thread, owning its entity, with pending types and pending procedures; a unit of the wave read by another unit failed it (its state changes under the reader). On the corpus one wave resolved the 230,769 declarations, with the same output bytes as one thread.
- **It was slower**: the jobs took 49 ms on 16 threads (215 ms on one), but the join, on one thread, took about 150 ms: for each unit it interns its signature again (the pending procedure type that each unit made of its own), gives its procedure its index and rewrites its facts. The check went from 143 to 231 ms to 301 to 500 ms on 16 threads. The resolution of one declaration on one thread is about 300 ns, the cost of the join of one unit.
- **What would change it**: a join that costs less than a resolution, so signatures that pend once for a shape and not once for each unit; and claims of many jobs at a time (the counter of 230,769 small jobs was 5.6% of the profile). Until a program measures the resolution above a tenth of its build, the declarations stay on one thread, and the units of layer 3 wait on names there.

## The state of layer 3

- **The check stays between the rounds.** `check` is `check_begin` then `check_end` (`src/check_declaration.c`); a workspace that gives messages keeps its `Checker` in its arena, calls `check_continue` for the texts of each round, and `check_end` and the code once, after the last round. A plain compile has no waits, and its output bytes are the ones of the compiler before the layer.
- **The units** (`src/check_unit.c`): the resolution of a declaration of a file, the body of a procedure that no other body holds, and a directive statement of a file. A nested literal, a local declaration and an instance are parts of the unit around them. A unit that waits leaves its declaration `ENTITY_WAITING` or its body `procedure_waiting`; a unit that reads it waits on it, and the unit around a nested unit that waits waits on it.
- **A wait** holds its unit, its target (a name and the file whose scope lacks it, an entity or a body) and a place in the text of its unit. The place decides which declaration has no Typechecked message yet.
- **The wake of a round**: a unit is ready when each of its waits is a name that the scope of its file has now, or a unit that is ready, until no unit becomes ready. A ready declaration returns to unresolved, a ready body to not done; then the round resolves the declarations that are unresolved, checks the statements that woke and the new ones, and checks the bodies that are not done, in the order of the first check, on one thread.
- **What a unit that checks again keeps**: a record keeps its type, because a unit read it while it waited; a procedure literal takes back the procedure that its first check registered (`procedure_register` while `rechecking`), so no copy of a procedure stays. Its entities, constants and the types of its first check stay unused.
- **The speculation**: a missing name or a read of a waiting declaration fails the speculation of a body, as a diagnostic does; the body then checks on one thread, where it waits. A body whose declaration waits does not speculate.
- **The test**: `tests/messages_wait.fm` reads `message_checked`: the first round checks 15 units (the module and its prelude), the second 2 (the added `MISSING` and the body that waited on it).
- **With no addition**, the waiting units check again with no waits, so the diagnostics are the ones of a plain compile of the same sources.

## The state of layer 2 in pure Formula

- **Implemented and measured in `src/checker/`** (2026-12-07). Phase 2 resolves declarations in three ordered stages across both 1 and N threads: `.Type` declarations and `finalize_deferred_type_layouts` first, then `.Proc` signatures, then `.Global` types.
- **Cheap zero-copy join (`run_pass2_parallel_procs`, `src/checker/decls.fm`)**: when `thread_count >= 2` and at least 256 non-polymorphic procedures resolve, workers claim chunks of 64 procedures at a time and write `Field_Info` records directly into atomic 1,024-field slabs of `Program.fields`. Any uninterned `^T` or `[]T` parameter or return type pends in a per-worker list instead of taking a lock. The serial join runs in ascending `Symbol_Id` order, interns only pending `^T`/`[]T` types, writes each `Type_Info` directly without copying fields or re-hashing signatures, and replays any deferred declaration at its exact canonical slot.
- **Lock-free Pass 4 pending structural types (`src/checker/pass4.fm`, `src/checker/types.fm`)**: when `allow_parallel_type_lock` is false (`typeid_of`, `std:reflect`, or `#run` present), Pass 4 workers allocate pending structural types (`^T`, `[]T`, `[N]T`, `#simd`, `tuple2`, `#rel` pointer/slice) in disjoint upper-half slices of `Program.types` and `Program.fields`, plus worker-local `any` coercion records. The canonical serial join interns pending types, rewrites local and AST `node_types` only for bodies that created pending types, and interleaves deferred bodies in ascending `Symbol_Id` order.
- **O(1) `Scope` check fast path (`Program.has_scope_type_ref`)**: `type_contains_scope` and `validate_proc_scope_rules` return in one branch when the program does not reference `Scope` or `#scope_caller`, eliminating O(N^2) DFS traversals during Pass 2 on large GUI codebases.
- **Measures** (2026-12-07, `stage3_release`, 16 threads, best of 3):
  - 1,000,054-line corpus (`build/corpus.fm`, 230,773 procs): `check.pass2` 110.9 ms -> 37.7 ms (2.94x), `check` 205.0 ms -> 116.8 ms (1.76x, 8.56M l/s), total 263.3 ms -> 174.4 ms (5.73M l/s).
  - `src/driver` (150k lines): `check.pass2` 7.64 ms -> 4.55 ms (1.68x), `check` 33.3 ms -> 31.0 ms, total 93.4 ms -> 91.5 ms.
  - Modus kernel (`build/modus/modulus`, 42.9k lines): `check.pass2` 3.71 ms -> 1.88 ms (1.97x), `check` 20.6 ms -> 12.2 ms (1.70x), total 30.4 ms -> 18.4 ms (2.33M l/s).
  - `gui_toolkit/examples/showcase` (269.5k lines, 30.6k types, `typeid_of`/`std:reflect`): `check.pass2` 132.5 ms -> 22.8 ms (5.82x), `check` 324.1 ms -> 208.4 ms (1.56x), total 516.9 ms -> 399.4 ms.
  - 10,000-proc unique-array + `typeid_of` corpus: `check.pass2` 3.29 ms -> 1.47 ms (2.23x), `check.pass4` 17.60 ms -> 8.62 ms (2.04x), `check` 22.24 ms -> 11.22 ms (1.98x).
  - Bit-identical output verified at 1, 4, and 16 threads and under `--schedule-seed` shuffles across all targets.

## Pass 4 restart measure

- **Measured on `src/driver`** (2026-12-08, `--cache never --release`, `stage3_release` compiling itself):
  - **Procedures checked in Pass 4**: 2,359 in the main parallel wave, plus 29 in five small demand-driven tail waves (11, 5, 5, 4, 4, each below `PASS4_MIN_PARALLEL_PROCS` = 32), for 2,388 total procedures.
  - **`--threads 1`**: 2,359 checked sequentially (0 restarts, 0.00%).
  - **`--threads 4` and `--threads 16`** (identical counts across both thread counts):
    - Wave 0 succeeded: 2,280 (96.65% of the main wave).
    - Wave 0 deferred (unique procedures restarted): 79 (3.35% of 2,359; 3.31% of 2,388).
    - Canonical prefix warmed sequentially before wave 1: 16.
    - Wave 1 attempted: 63 -> succeeded: 18, deferred to sequential fallback: 45.
    - Total restart attempts (79 wave-0 deferrals + 45 wave-1 deferrals = 124): 5.26% of 2,359 (5.19% of 2,388).
  - **Determinism**: `--threads 1`, `--threads 4`, and `--threads 16` produced identical binaries (SHA-256 `3e9f639949713fc81a044f1e4ab227c96128546c29a068eff6fb27459cf3854d`).
- **Decision**: both unique restarts (3.35%) and total restart attempts (5.26%) stay well below the 10% threshold. The speculative restart design remains in place; a checker that yields in place is not required.

## The layers

1. **Done: pending types and fields for the bodies.** A speculative body that makes a structural type or `any` coercion passes even with `typeid_of`/`std:reflect`; the canonical join interns its types and rewrites its facts.
2. **Done: parallel Pass 2 procedure declarations with zero-copy cheap join.** Chunked 64-proc claims, atomic 1,024-field slabs, pending `^T`/`[]T`, and canonical ascending `Symbol_Id` join give 2.94x Pass 2 speedup on the 1M-line corpus with bit-identical output at 1 and 16 threads.
3. **Done: a missing name as a wait**, and the rounds of the messages replaced by the units that wait (see "The state of layer 3"). Test: `tests/messages_wait.fm` with no check of the whole module again; a count of the units that each round checks.
4. **Deferred by measurement: the checker that yields in place.** Measured Pass 4 restarts on `src/driver` are 3.35% unique / 5.26% total at 4 and 16 threads (below 10%).

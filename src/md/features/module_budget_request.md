# Two-bound budgets and module floors

The site and the module generator read window dimensions before Formula
evaluates imported constants. State the maximum as an integer literal.
When the layout depends on another module, check the literal against the
layout with `#assert`. This keeps the compiler responsible for arithmetic.
An unresolved dimension in the generator can omit the window pages from the floor.

Status: Accepted. Four-layer memory architecture: Layer 1 (two-bound kernel budgets `budget_tree` + live `Budget_Update`), Layer 2 (`root` three-profile hierarchy, `apps` container, deletion of `Budget_Grow`, and two-tier `Floor`), Layer 3 (synchronous purgeable/reclaimable memory via `Commit_Flags.Reclaimable` and `.Pin`), and Layer 4 (container memory pressure word `Normal`/`High`/`Critical` + `Word_Wait`). The earlier study and its measures are in [`docs/research/budgets_as_policy_study.md`](../../../docs/research/budgets_as_policy_study.md) and [`docs/research/budgets_as_policy_critique.md`](../../../docs/research/budgets_as_policy_critique.md). Physical frame allocation for committed pages is a separate design: [frames_of_a_process.md](frames_of_a_process.md).

## Purpose

A process runs inside a kernel budget that bounds pages, processes, threads, processor time, and log records. A starter pays each child budget from its own budget. This file records the two-bound page model `(reserved, limit)` in the kernel, the three budget profiles in `root`, and the two-tier module floor model.

The guide for budgets is [`docs/ARCHITECTURE.md`](../../../docs/ARCHITECTURE.md), "K1. Handle table". The governing properties are [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "14. Memory is supplied by the caller" and "20. No ambient access".

## Constraints

- **A process never grants itself memory.** A value in a module file is a fact, never a grant.
- **Reserved pages never fail for global memory pressure.** Any page spend inside `0 .. reserved` succeeds unconditionally and leaks zero state about sibling budgets.
- **Elastic memory grows in place and returns immediately.** A process grows an existing uncommitted arena with `Memory_Commit` and returns pages to siblings with `Memory_Decommit`, with zero extra kernel operations and zero root-ring round trips.
- **Minimal kernel interface.** One new parent-only operation (`Budget_Update`, op 37, gated by `Right.Control`) adjusts live bounds and replaces `Budget_Grow` and `Screen_Budget`; purgeable caches (`Commit_Flags.Reclaimable`, `.Pin`) and container pressure notification (`Word_Wait` on a read-only pressure page) add zero new kernel operations.
- **Applications cannot starve system services.** System headroom stays outside the application container ceiling so recovery tools (`unlock`, `console`, `monitor`, `debugger`) start even when applications exhaust their container.
- **Secret-handling processes share no pool.** A budget with `limit == reserved` never touches an ancestor pool and has zero cross-budget channel.
- **A module from another project runs without hand-written object lists.** Its floor is mechanical from the binary; its growth is elastic up to its container ceiling.

## Kernel model: two-bound budget tree

The kernel replaces the single-integer page budget with a hierarchy of two-bound nodes in the freestanding package `src/modulus/budget_tree`. Every change to budget page accounting goes through `budget_tree` under `frame_lock`; a host test parses every source file in `src/modulus/` and rejects any direct mutation outside `budget_tree`.

Each budget node tracks:

- `reserved`: guaranteed pages reserved at `Budget_Create`. Never overcommitted.
- `limit`: page ceiling for this budget and its descendants (`reserved <= limit <= parent.limit`).
- `own`: physical or demand-reserved pages paid directly by this budget.
- `child_sub_used`: sum of `child.sub_used` across live direct children.
- `sub_used`: `own + child_sub_used`, the physical and demand-reserved pages held by this subtree.
- `child_charge`: sum of `child.charge` across live direct children.
- `charge`: `max(reserved, own + child_charge)`, the effective page charge of this subtree on its parent.
- `peak_used`: largest `own + child_charge` observed since creation.
- `elastic_cooldown_until_ms`: timestamp until which elastic spends above `reserved` are refused after a shared-pool exhaustion.
- `elastic_refusals`: count of elastic spends refused due to shared-pool exhaustion.

**Hierarchical invariants.** Every live node `b` maintains:

1. `b.reserved <= b.limit`, and `b.limit <= parent.limit` for every non-root node.
2. `b.sub_used == b.own + b.child_sub_used`.
3. `b.charge == max(b.reserved, b.own + b.child_charge)`.
4. `b.charge <= b.limit` at every node, including the root node (`root.reserved == 0`, `root.limit == machine_total_pages`).

Because `b.charge <= b.limit` holds at every node and `c.sub_used <= c.charge` holds inductively for every child `c`, `b.sub_used <= b.charge <= b.limit` holds everywhere. Frame conservation in `frames_check` is exact:

```text
free_frames + stacked == (machine_total_pages - root.sub_used) + reserved_pages - taken
```

**Available headroom (`available_own`).** A budget's own remaining page headroom is `b.limit - (b.own + b.child_charge)`. This value depends only on `b` and its descendants, never on its parent or siblings.

**Spend (`Memory_Create`, `Memory_Commit`, page tables, thread areas, wait rooms, log rings).**

- If `n > available_own(b)`, the kernel refuses with `Budget_Or_Capacity_Exhausted` immediately without touching ancestors or latching any cooldown.
- Compute `delta = max(b.reserved, b.own + b.child_charge + n) - b.charge`.
- If `delta == 0`, the spend stays inside `b.reserved`. It never checks cooldown, never checks ancestor limits, and always succeeds.
- If `delta > 0`, the spend is elastic. If `now_ms < b.elastic_cooldown_until_ms`, the kernel refuses without touching ancestors. Otherwise it walks ancestors up to the root checking `d <= a.limit - (a.own + a.child_charge)` at each ancestor `a`.
- If any ancestor lacks headroom, the kernel latches `b.elastic_cooldown_until_ms = now_ms + cooldown_ms` (default 1000 ms), increments `b.elastic_refusals`, leaves the tree untouched, and refuses with `Budget_Or_Capacity_Exhausted` and zero ancestor amount in the error record.
- If all ancestors accept, the kernel updates `own`, `sub_used`, `child_charge`, `charge`, and `peak_used` up to the root without latching any cooldown.

**Return (`Memory_Decommit`, region destroy, table free, thread/process exit).** Decrements `own` and `sub_used` and recomputes `charge` up the ancestor chain immediately. Freed elastic pages become available to siblings at once without closing any budget handle.

**Create child (`Budget_Create`).**

- `Budget_Create` takes `limit_pages` in `values[6]` (`Budget_Amounts.limit_pages`).
- When `limit_pages == 0`, the kernel sets `limit = reserved` (strict budget).
- When `0 < limit_pages < reserved`, the kernel refuses with `Argument_Refused`.
- When `limit_pages > parent.limit`, the kernel refuses with `Budget_Or_Capacity_Exhausted`.
- Creating a child adds `reserved` to `parent.child_charge` and propagates any positive charge delta up the ancestor chain under the same elastic and cooldown rules. Creating a child with `reserved == 0` propagates `delta == 0` and succeeds regardless of sibling pressure.
- A child process can create elastic sub-budgets with `Budget_Create` without holding a root ring.

**Live parent adjustment (`Budget_Update`, operation 37).**

- `Budget_Update(budget, new_reserved, new_limit)` updates `(reserved, limit)` on a live non-root child budget in place under `frame_lock`.
- Gated by `Right.Control` on the budget handle. Creators hold `Control` on child budgets; `system.process_start` strips `Control` when giving `CONTEXT_BUDGET` to a started process, so a process can never raise its own bounds.
- Validates `new_reserved <= new_limit <= parent.limit` (`new_limit == 0` defaults to `new_reserved`), `new_limit >= own + child_charge`, and `new_limit >= child.limit` for every live direct child.
- Raising `reserved` propagates any positive charge delta up the ancestor chain atomically; lowering `reserved` immediately returns unused reservation charge to ancestors.

**Release child (`Handle_Close` on last budget handle).** Transfers `child.own` directly to `parent.own`, reparents live regions, processes, threads, and grandchildren to `parent`, removes `child.charge`, and adds `child.child_charge` to `parent.child_charge`. Because `child.own + child.child_charge <= child.charge`, releasing a child never increases any ancestor's charge and never fails.

**Read (`Budget_Read`) and `Process_Report`.**

- `Budget_Read(budget, Budget_Read_Kind.Amounts)` (`values[1] == 0`): returns `available_own(budget)` in `results[0]`, followed by `processes`, `threads`, `processor`, `log_records`, `processor_used`, and `log_refused`. It leaks zero information about parent or sibling budgets.
- `Budget_Read(budget, Budget_Read_Kind.Page_Bounds)` (`values[1] == 1`): returns `reserved`, `limit`, `own`, `sub_used`, `charge`, `peak_used`, and `elastic_refusals` in `results[0..6]`.
- Values of `values[1]` above `1` return `Argument_Refused`.
- `Process_Report.budget_peak_pages` reports `node.peak_used` directly, replacing `budget_least_pages`.

**Side-channel mitigation.**

- Budgets with `limit == reserved` never enter the shared pool and have zero cross-budget channel.
- Elastic budgets (`limit > reserved`) run at full memory speed on all succeeding commits and all commits inside `reserved`. The per-budget refusal cooldown (`ELASTIC_REFUSAL_COOLDOWN_MS`, 1000 ms) latches only when an elastic spend fails due to shared-pool exhaustion, bounding the cross-budget observation rate to one bit per second while never stalling legitimate growth.
- Refusals on shared-pool exhaustion report zero ancestor or sibling amounts in `Error_Record`.

## The chosen form

`root` organizes process budgets into three clear profiles under the root budget (`reserved = 0`, `limit = machine_total_pages`):

1. **Strict system services (directly under `root`, `reserved = start_floor`, `limit = start_floor`).**
   - Driven by data, never hardcoded: a service runs strict only when marked `budget_strict = 1` in `resources/default_plan.lex` (encoded into the signed `default_plan_values` boot-image resource) or in principal 0's live plan.
   - Secret-handling services (`unlock`, `tpm`, `entropy`) ship with `budget_strict = 1` so they hold zero shared-pool headroom and zero side-channel.
   - Plans can mark any other module strict (`budget_strict = 1`) or relax it (`budget_strict = 0`).
2. **Elastic system services (directly under `root`, `reserved = start_floor`, `limit = planned_limit`).**
   - Default for all non-sensitive system services (`src/modules/system/*`): they reserve only `start_floor` at boot and grow elastically up to their planned limit (or default elastic limit).
   - Idle services do not lock speculative `2 × floor` reservations on a 1 GiB machine, and start order does not starve later rows.
   - Their elastic headroom (`start_floor .. planned_limit`) draws from `root`'s pool, which applications cannot exhaust because `apps` is capped below `machine_total_pages - system_headroom`.
3. **Applications, demonstrations, and disk processes (under the `apps` container budget).**
   - `root` creates one `apps` container budget under the root budget with `reserved = 0` and `limit = machine_total_pages - system_headroom`.
   - `system_headroom` is plan-configurable (default 20% of machine pages, with a minimum floor that guarantees `unlock`, `console`, `monitor`, and `debugger` start on a 1 GiB machine).
   - Each application, demonstration, or disk process receives `reserved = load_floor` and `limit = min(apps.limit, policy_limit)`.

### The pages of the class are a ceiling

The `disk_processes` container budget and per-principal session budgets use `reserved = 0` and a bounded `limit`, locking zero pages while idle and removing the close-and-recreate-when-idle path.

### The size, part by part

Plan rows set per-module elastic ceilings (`pages` or `share_parts` of machine RAM, `processor`, `log_records`, `screen_pages`, or `budget_strict = 1`), and principal 0's `system_headroom_parts` sizes the `apps` container ceiling live via `Budget_Update`. `Root_Command.Screen_Budget` remains for cross-process compositor and `remote_display` display surfaces because those surfaces belong to the display owner and are replaced atomically on screen resize.

**Removed mechanisms.** The root-ring `Budget_Grow` command, its budget-growth policy package and root handler, unbounded start options (`Start_Budget_Option.Unbounded`, `Budget_Size_Kind.unbounded`, `start(name, "unbounded")`), growth reserve/period plan fields, and desktop Shift+Enter unbounded start are removed completely. Every elastic budget grows directly through `Memory_Commit` and shrinks directly through `Memory_Decommit`.

## The floor of a start

### The floor is counted whole

The host and native builders must recognize the same process entry regardless of line breaks. Formula permits a module declaration, imports, export attributes and the procedure on one line. Export discovery and floor calculation use the same module boundaries. Only module declarations supply the entry, integer constants, budget, start objects and child budgets. Separators inside literals, comments and procedure bodies cannot introduce declarations. A line break inside an export signature does not end the signature. Missing the entry omits both the export and its counted floor. The starter still refuses a file without a usable floor.

- **System modules (`src/modules/system/*`).** Keep the full counted `Floor` (module, load, threads, window, screen, `MODULE_START_OBJECTS`, `PACKAGE_START_OBJECTS`, `MODULE_START_BUDGETS`, children, wiring, and given object page tables) and the build-time proof that the default start list boots inside a 1 GiB machine.
- **Applications, demonstrations, tests, and disk modules.** Use a mechanical load floor computed from the binary (module segments, initial stack, context page, own log ring, and load page tables). `MODULE_START_OBJECTS`, `PACKAGE_START_OBJECTS`, and `system.ready()` peak checks are optional for non-system modules because their working memory grows elastically above `reserved = load_floor`.

### The sum first

Before the start policy launches the first row, `root` sums the start floors of every row in the start list and keeps the system headroom and unstarted-row reserves so start order never starves a later system service.

### The first state of work

Each started module reports readiness on its ready ring (`system.ready()`). For Tier 1 system modules (`src/modules/system/*`), `root` compares the kernel peak against the start floor and logs `Budget_Peak_At_Ready` (plus `Budget_Floor_Passed` if peak exceeds floor).

### The peak of a budget

The kernel tracks `node.peak_used = max(peak_used, own + child_charge)` in `budget_tree` and exposes it through `Budget_Read(.Page_Bounds)` and `Process_Report.budget_peak_pages`.

## Synchronous purgeable memory (Layer 3)

`Memory_Commit` adds two mutually exclusive flags in `op.Commit_Flags` with zero new kernel operations (`Reclaimable = 2`, `Pin = 3`; valid flag sets are `{}`, `{.Frames_Now}`, `{.Decommit}`, `{.Reclaimable}`, and `{.Pin}`), restricted to single-process, single-mapping `Uncommitted` objects (never `Contiguous`, IOMMU-declared, or recorded, and never given to another process via `Handle_Give` while `reclaimable_pages > 0`):

- `.Reclaimable`: demotes enclosing large entries, clears PTEs with TLB shoot-down, keeps frames intact in RAM with `SLOT_COMMITTED | SLOT_RECLAIMABLE` set, and enqueues the object onto the kernel FIFO/LRU `reclaim_queue` (`src/modulus/reclaim_queue`). Touching an unpinned `SLOT_RECLAIMABLE` page faults (`page_committed` requires `SLOT_RECLAIMABLE == 0`) and `Memory_Map` never installs a PTE for it. Strict budgets (`limit == reserved`) never expose reclaimable pages to other budgets.
- `.Pin`: clears `SLOT_RECLAIMABLE`, unlinks the object when `reclaimable_pages` reaches zero, restores PTEs for intact mapped pages, clears `SLOT_DISCARDED` on reclaimed pages, and returns `(intact, discarded)` in completion words `values[0]` and `values[1]` (zero silent corruption; discarded pages remain uncommitted so the caller recomputes them explicitly).
- **Synchronous reclaim in `Memory_Commit` (and page-spending operations):** before latching a refusal cooldown or returning `Budget_Or_Capacity_Exhausted`, the kernel probes the bottleneck budget (`budget_tree.probe_spend`) and synchronously reclaims oldest `SLOT_RECLAIMABLE` pages under `frame_lock` (bounded per call by `RECLAIM_WORK_BOUND = 4096` pages, scanning from each region's `reclaim_cursor`). Victim eligibility (`budget_tree.can_reclaim_victim`) requires: elastic victim (`limit > reserved`), victim inside `bottleneck`'s subtree, non-escalation (a depth >= 2 caller inside a container such as `apps` can reclaim only inside its own depth-1 container and never from a peer system service under `root`, whereas `root` and depth-1 system services can reclaim from `apps`), and effective relief (reclaiming actually lowers `bottleneck.charge` or caller demand). Reclaimed frames return immediately via `frames_free_held` and `budget_pages_give_back`, their slots become `SLOT_DISCARDED` with `SLOT_COMMITTED` cleared, and the caller's spend succeeds on the first try.

## Container memory pressure word (Layer 4)

`Budget_Read` with `Budget_Read_Kind.Pressure_Page = 2` (zero new kernel operations) returns a read-only `Memory` handle (`{.Read, .Give}`, one 4 KiB page carrying `op.Budget_Pressure_Page` at offset 0) for any live budget, paid by the caller's budget on first open and shared across watchers:

- `level` (`op.Memory_Pressure_Level`: `Normal = 0`, `High = 1`, `Critical = 2`) sits at offset 0 so any watcher subscribes with existing `Word_Wait(&page.level, seen)` and zero polling.
- Pressure tracks **non-reclaimable** pages (`sub_used - sub_reclaimable`) against `limit` via `src/modulus/memory_pressure`: rises to `High` at `>= 80%`, rises to `Critical` at `>= 95%` or on reclaim exhaustion, drops from `Critical` to `High` below `85%`, and drops to `Normal` below `70%`.
- Whenever `spend`, `give_back`, `.Reclaimable`/`.Pin`, `Budget_Update`, or reclaim exhaustion changes a watched budget's level, the kernel atomically updates `Budget_Pressure_Page` and calls `word_wake` under `frame_lock` (`Frame < Wait < Run`).
- `root` opens and maps `apps_budget`'s pressure page in `budgets_start()`, watches `apps_pressure_page.level` on its `Wait_Set`, logs `Apps_Memory_Pressure_Changed`, and sends `display.Control.Memory_Pressure` to `compositor`, which posts a desktop `Critical` notification when application memory reaches `Critical`.

## Refused forms

- **A single-integer budget with a root-ring `Budget_Grow` command.** Forces processes to open second budget handles, cannot extend an existing uncommitted arena in place, requires a root ring in every growing process, and relies on idle handle close to return memory.
- **Defaulting every system service to `limit == reserved`.** Breaks dynamic system services (`storage`, `compositor`, `wiring`, `powerbox`, `recipes`, `network`, `console`, `debugger`) whose working memory grows with open stores, windows, connections, and builds.
- **Overcommitting `reserved`.** Breaks the guarantee that committed or reserved pages never fail for sibling pressure and opens a side-channel inside reserved memory.
- **Latching cooldown on succeeding elastic commits.** Stalls legitimate arena growth by one second per commit.
- **Checking only `sub_used <= limit` instead of `charge <= limit`.** Allows an elastic sibling to spend another sibling's unused `reserved` pages and violate the reservation guarantee.
- **A separate kernel resize operation (`Budget_Resize`).** Adds kernel surface when `(reserved, limit)` at `Budget_Create` plus `Memory_Commit` / `Memory_Decommit` handles growth and return with zero new operations.
- **Keeping `pages = unbounded` alongside elastic limits.** Every application under `apps` is elastic up to its ceiling by default; a separate unbounded option duplicates the default.

## Subtle points

- **Multi-level reservation shielding.** If a parent `P` has `reserved > own + child_charge` and an elastic child `C` grows above `C.reserved`, the propagated charge delta shrinks to zero once absorbed by `P.reserved`, so ancestors above `P` are neither checked nor charged.
- **Releasing a mid-tree budget with live objects and grandchildren.** Moving `child.own` to `parent.own` and reparenting grandchildren keeps `parent.sub_used` constant and never increases `parent.charge` because `child.own + child.child_charge <= child.charge`.
- **Residual channel between elastic budgets.** Two elastic processes sharing `apps` can observe shared-pool exhaustion at most once per cooldown period (default one second). Secret-handling services avoid the channel completely by using `limit == reserved`.

## State

Layer 1 (built): `src/modulus/budget_tree` with exhaustive host tests and AST guard, `Budget_Create` (`limit_pages` in `values[6]`), `Budget_Read` (`Budget_Read_Kind` in `values[1]`), `Budget_Update` (operation 37, gated by `Right.Control`, stripped from `CONTEXT_BUDGET`), `Process_Report.budget_peak_pages`, and kernel integration (`x86-64` and `wasm64p32`).

Layer 2 (built): `src/library/internal/root/budget_policy` three-profile hierarchy (`apps` container, strict vs elastic system services, zero-reserved disk/session containers) in `root`, deletion of `Budget_Grow`, `unbounded`, and Shift+Enter unbounded start, two-tier `Floor` (`Budget_Floor_Passed` checked for Tier 1 system services only), and live QEMU Day-1 breaking + `Budget_Update` tests in `src/modules/demonstrations/budget/main.fm`.

Layer 3 (built): `Commit_Flag.Reclaimable` and `.Pin` on `Memory_Commit` (0 new kernel ops), pure `src/modulus/reclaim_queue` FIFO/LRU queue + `budget_tree.probe_spend` and `can_reclaim_victim` with host tests, bounded synchronous reclaim under `frame_lock` before refusal cooldown, and live QEMU single- and two-process reclaim tests.

Layer 4 (built): `Budget_Read_Kind.Pressure_Page` (0 new kernel ops), `src/modulus/memory_pressure` hysteresis state machine + `budget_tree` non-reclaimable tracking with host tests, kernel `Budget_Pressure_Page` read-only shared page with `Word_Wake` on transitions, `root` + `compositor` `apps` pressure consumer, and live QEMU hysteresis + `Word_Wait` test.

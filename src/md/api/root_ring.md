# The root ring and the context of a process that the root service starts

The root ring is the border between the root service and each process that asks it for a start, a connection, a revocation or a command of the principals. The context is the border between the root service and each process that it starts. Both carry authority, so a word of either must never become a right that its writer was not given.

## Purpose

- A process sends a command on its root ring only when its start grant set gives it that command. The start grant set is the set of start grants and the terms that the root service gave the process at its start.
- A word of a record becomes a command or a member of an enumeration at one place, which refuses a word that names no member.
- Each refused command gets one error record, written by one known party.
- Each handle that a start gives takes its own context slot, and each value its own index: no start grant set loses a handle or a value in silence because two of its parts have one number. This holds for each starter of the root service, the fixed starters too.
- The whole start grant set of a process is in one place, and a new module of the boot image cannot start with a start grant set that nobody wrote.

## Constraints

- The kind of a record and each word in it come from another process, which can be hostile ([`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "No ambient access: the other holes to close").
- A disk process has a nickname that its principal chose. A name gives no authority ([`docs/MODULE_CONTRACT.md`](../../../docs/MODULE_CONTRACT.md), "A module from a disk").
- A module is not built for a host test: each decision that a test must break lives in a package.
- A contract package imports no support package. The site reads the table of the context slots and the recorded grants from `src/library/modus/system/grants.fm`, and the start grant set of each process from the table `start_grant_sets` of `src/modules/system/root/start_grant_sets.fm`.
- A module is no package: the tool, the site and a host test read the source of the table, not the compiled table.

## The chosen form

**The development console.** Only the running boot service for the active Lexicons role can request this start for its own principal.
Its Connect grant carries the command but cannot authorize it alone. The root service checks the role against the live service slot.
It copies the lent record before validation because another mapping can still write the original.
The copy identifies one top-level console and pins its modules by boot image name and hash.
An image console's grant to Lexicons carries its connection serial, even if it opens storage later. The serial identifies the parent. It grants no store access.
The serial is a nonzero 32-bit ring tag. After wraparound, root skips tags that still identify live connections.
For a store request, root matches that serial to a live image console connected to the requesting Lexicons service.
It checks the principal and the parent's current private storage connection again. A history connection does not count.
The child receives a fresh read-only connection to the console store for that principal. Root derives the name from the child.
The storage service handle has no Give. The child cannot act for the principal or erase versions.
The child depends on the parent's private store connection and Lexicons connection. If either ends or the parent loses the grant, root stops the child.
Root tracks both connection slots until they close. A committed change of either role holder ends access. A refused change leaves the child running.
The console receives its desktop terminal, the read-only image and the read-only copy in the otherwise unused service slot.
It can write its own output to the system log. It cannot read the log or pass that right to an isolated module.
When the child stops, root closes its terminal too. Leaving the final lines on screen would keep keyboard focus away from the parent.
It needs no root ring to run a callable module in the isolated call host. Lexicons receives only Read on the process to observe its end.

The second result handle is a private startup ring between the child and Lexicons. Only a child that has bound every command sends Ready. It admits no input until Lexicons acknowledges Ready. If startup expires, the child stops. Lexicons keeps the root ring mapped until it closes both handles of a late answer. Other root requests wait for that cleanup or report a busy service. The ordinary ready ring cannot distinguish a successful start from a stop before readiness.
Lexicons checks that the child consumed the acknowledgement before returning its session identifier. Root reserves space for the result before taking a request. Delegated calls cannot close a process-owned session or use it as their parent.


**The contract** is the package `modus:contract/root_ring`: `Root_Command`, the enumerations of its words, the border procedures, the table of the senders, `refuse`, the decision of the dispatch and the name tables. The root service, the console and the processes that send a command agree on it. It holds no kernel operation, so it is a contract and not a part of `system`.

**Three steps for each record**, in this order. The first two are one pure procedure of the contract, `dispatch_decide`, which a host test and the fuzz target `root_ring` call with any word and any start grant set; the root service (`src/modules/system/root/root_ring.fm`) runs the third only when the decision says `Command`:

1. **The border.** `command_of_word` reads the kind. A word that names no command, and `None`, get `Operation_Unsupported` with the record `Unsupported` and the word, and nothing runs.
2. **The sender.** `sender_allowed` reads the table `ROOT_COMMAND_SENDERS` with the start grants of the sender, never its name. A process receives a root ring only with a start grant of `ROOT_RING_GRANTS` (Root_Ring, Connect, Principals, Debugger, Start_Policy, Plans, Screen_Capture). The start policy sends `Start` and `Stop` as the console does (the sender `Root_Ring_Or_Start_Policy`), and alone sends `Machine_Usable` ([../features/start_policy.md](../features/start_policy.md)). The holder of the role Plans, with the start grant Plans, alone sends `Plan_Roles`, which gives the root service the whole set of the role holders of an accepted plan of principal 0 ([../features/declarations.md](../features/declarations.md), "The apply as built"), and `Plan_Values`, which gives it the values of that plan ([../features/module_settings.md](../features/module_settings.md), "Plan records"); the console does not send them, as a process with Root_Ring would then name the holders of the trusted path with no dialog. The service of the remote display, with the start grant Screen_Capture, alone sends `Screen_Budget`, which grows the budgets of the compositor and of that service for a larger screen of memory, and gives them back ([../features/screen_of_memory.md](../features/screen_of_memory.md), "The growth of the budgets"); its root ring carries nothing else of its own, and a console cannot grow the budgets of the desktop. A refusal gets `No_Grant` before any other check, so a process learns nothing of a command that it cannot send. For `Connect` with the grant Connect and not Root_Ring, the decision also needs the fact that the list of the services of the start grant set names the service; the root service computes it from the start grant set (`start_grant_set_may_connect`) and passes it.
3. **The command.** One case of a whole switch runs it. The procedure that refuses names the call outcome and the kind of the error record together, at the place where it refuses (`root_ring.refuse`), and the completion holds them as they are ([call_outcome.md](call_outcome.md), "The borders of the rings"). The dispatch writes no record after the fact: a record that it rebuilt from a status and the state would be a second source of truth.

**The start grant set of a process** is one row of the table `start_grant_sets` (`src/modules/system/root/start_grant_sets.fm`): the name of the process, its start grants, and the other terms of its start grant set (the services that it can connect to, the blocks of its private store, the log with Give, the storage service with Give, the size of its terminal, a start on demand), with the reason of each in the comment above the row. Each module of the boot image with an entry has one row, the parts of the system that the root service starts itself too (the grant System_Part), and a process with no grant has a row with no grant. A delegated service that the root service starts in its own way, with a ring and a region that no grant names, is a part of the system (`wiring`, `disk_processes`, `devices`, `principals`); a service that takes only the handles of its grants is not (`plans`, `recipes`, `lexicons`: Serve, Store, and for `plans` the boot image, Connect and Plans), so the generic start gives it its private store. The site checks each process against its start grant set, including the test processes declared under `tools/modustool/machine`. The table must name each process once. The service list must agree with the System_Part grant. Only serving parts have Serve. Only the compositor also has Connect, limited to sound, notifications and network. The start grant set is read one time, at the start (`start_grant_set_of`), and kept in `Started.start_grant_set`. Each rule after the start reads `Started.start_grant_set`: the sender of a command, the grant of a connection, the debug access, a replacement. A disk process has the start grant set of the row of its nickname in the disk grant table: the grant Store at most, so no root ring. What changed: the grants were a switch `grants_of` and the terms a second table beside it, so a reader of a start grant set read two places, and a module that no case named had the zero start grant set in silence.

**The context slots** are one table: the `GRANT_` constants of `src/library/modus/system/grants.fm`, for the handles 0 to 13 and the values that the root service and its process agree on. Two roles share a context slot only when no process holds both. Each starter of the root service writes each handle with `system.grant_put`, and each value with `system.value_put`, `system.values_put` (a value of several words, written whole or not at all) or `system.range_mapped_put` (the bit of a fixed range). Each one refuses a place that is taken already and writes nothing there; `grant_put` also refuses the slot of the budget, which the loader writes, and `value_put` the indexes of the seed, of its strength and of the fixed ranges, which `random.values_with_seed` and `range_mapped_put` write. The first refusal is kept in the record that the starter builds (`Context_Refusal`), and the starter reads it once, before the start (`context_refused`): a refused write stops the start with one line that names the slot or the index. This holds for the start of a process by its name, a disk process, a terminal, and the fixed starters: the input service, the compositor, the device services, the TPM service and `shortage`, each with its own layout (`pci.GRANT_`, `tpm_service.SERVICE_`, `INPUT_GRANT_`, `COMPOSITOR_GRANT_`). A support package that reads a slot names the constant of the table (`terminal.GRANT_RING :: system.GRANT_TERMINAL_RING`). A contract package keeps its number, and the root service checks it against the table with `#assert`, so the build stops when the two differ.

**The `unlock` of the root service** is one record, `Unlock_Run`, with one stage: Stopped, Starting, Running, Stop_Asked. The stage says when `start` takes the name `unlock`, whether a stop counts toward the bound of its restarts, and whether a reader of the records sees a principal that is created.

**Reading grants for a sampled process.** A console can ask for a
process by name. The monitor instead supplies the kernel slot and
serial together, without a name. A display name can be a disk nickname
or match a process in a different session. The root service applies
the same principal scope to both queries. A missing or reused slot
never falls back to a name.

## The refused forms

- **A cast of the kind, then a `#partial switch`.** A word past the last member became a member that does not exist, and a new command with no case compiled and answered `Bad_Operation`.
- **The start grant set read again from the name at each command.** The nickname of a disk process is a name that the principal chose: a rule by name is a rule that a name can meet. The rule had to rely on a refusal of the nickname at its start.
- **One boolean expression for the sender.** It named each exception in one line, and the reader could not see which grant sends which command.
- **A chain of `command != ...` for the record that the command wrote itself.** A new command that writes its record and is missing from the chain had its record written over.
- **The table of the context slots in `src/library/modus/contract/root_ring`.** The contract packages of the readers would import it, but the site reads the table of `system`, and `system` already names the slots for the support packages.
- **A table of the start grant sets indexed by an enumeration of the modules.** The compiler would then refuse a missing row, but the enumeration would be a second list of the modules beside the module descriptions, which the tool would have to generate or check; the check of the tool against the module descriptions is the one list.
- **A default row for each other module.** It is the form that the table replaced: a new module got the zero start grant set with no line that said so.
- **The grants in the source of each module.** A module would state its own authority; the root service is the one that decides it, and a reader finds every start grant set in one file.
- **A return value of each giver of a page in place of the refusal record.** Each giver (the date page, the font outlines, the debug image) would need a result, and each caller a check; one record that the starter reads once covers them all, and no write can be forgotten.
- **The dispatch tested only in a machine.** The decision of the border and the sender reads no state; in the module, a host test and a fuzz target cannot call it.

## Subtle points

- **The order of the steps is a rule.** The border comes first, then the sender, then the command. A refusal of the sender never says whether the name exists.
- **A disk process has no root ring.** The test that breaks the design first is a disk process whose nickname is the name of a privileged process (`console`, `unlock`, `remote`), which sends each command: `root_ring_test.odin` tries each start grant outside `ROOT_RING_GRANTS`, alone and together, and each command is refused.
- **The terminal text is the handle 4.** It was the handle 7, which is the call ring of the private store: a start grant set with the grants Terminal and Store would have lost its store. The log service, the one holder of Log_Records, has a window.
- **The error record of `Machine_Seal` with Secure Boot off** is `Refused` with the unit Principals: the general rule of `No_Right` no longer comes before it. `Machine_Passphrase` never reads Secure Boot, and its records did not change.
- **The records of a refused `Replace`** (`by` past the entries, a name of no module, a module that replaces itself, a chain, a row that no signature names, a full table, no grant Replace) are written by `replace` where each refuses, with its outcome.
- **One mapping from a start grant set to its handles.** `root_ring.start_grant_set_handles` gives the handles of a start grant set, and `system.START_GRANT_SET_HANDLE_SLOTS` the context slot of each. The start writes a handle by that mapping only, and refuses a handle that the mapping does not give, so the test of the tool that reads each row of `start_grant_sets` checks what the start does.
- **The compositor writes its framebuffer slot once.** It held the framebuffer of the firmware, then the screen pages over it; a checked write takes one handle, so the start chooses first and writes once.
- **The terms of a row hold no comment.** The site shows the terms as the source writes them, on one line; a comment inside them would show as code, so the reader refuses it, and the reason goes above the row.
- **A row with no grant reserves no nickname.** A disk process does not take a nickname that `start_grant_sets` gives a grant or a term (`start_grant_set_names_the_process`), as the name would carry an authority that its principal did not give. A row with no grant and no term carries none: a nickname of a module of the boot image is still refused for that module, and a nickname of a module that this image does not hold (`shortage` on a normal image) stays free, as before the one table.
- **The layout of a device service before the device.** The start of a device service tries each slot that its layout can take (`pci.service_context_trial`, with the ring of its contract) before it arms the device: a refusal leaves the device with no bus master and no message interrupt. Each real start takes a part of those slots.
- **The context of a terminal in its package.** `terminal.context_of` writes the context of a terminal, so a host test reads the layout that the root service starts it with; the decision of each starter, `system.context_refusal_of`, has its host test too. The other starters (the input service, the compositor, the TPM service, `shortage`) write a few slots of their own layouts in the module, which no host test builds.
- **The start policy is the one sender that the root service restricts by its state, past the table.** The table lets the grant Start_Policy send `Start`, `Stop`, `Machine_Usable` and `Wire`; the wiring of a start policy takes only a writer that it starts and a reader that it started, and `Wire` only gives its list page and the way back of its lent numbers (`output.start_policy_row_allowed`, [../features/module_outputs.md](../features/module_outputs.md), "The decisions of the wiring rows"); the procedure of each command then takes them only from the start policy that runs, stops only a process that it asked for, refuses each other `Stop` with `Absent` whether the name runs or not, and refuses a `Start` of a name that runs with `Exists` and of a start policy with `Reserved` (the private part `start_policy_rules`, which the host tests). The grant gives no window (`start_grant_set_handles`), as the start policy starts before the compositor.
- **The name before the border.** The dispatch unpacks the name of `values[0..4]` before the decision, as `Connect` needs it for the list of the start grant set. The unpack reads no state and the decision reads only whether the list names it, so a refused record still learns nothing.
- **A nested start never takes the place of a start that runs.** `start_place_take` marks the place that it takes (`Started.reserved`) before any step that can start another process, such as a service that starts on demand at the connection to the private store; each search of a free place skips a marked place, and `release` clears it.

## State

Built: the package `root_ring` with its host tests, the dispatch in three steps with the pure decision `dispatch_decide` and the fuzz target `root_ring` ([../infrastructure/fuzzing.md](../infrastructure/fuzzing.md)), the start grant set in `Started.start_grant_set`, the one table `start_grant_sets` with its check before each build and its reader of the site, the table of the context slots with the checked writes of the handles and the values for each starter and their host tests, the stage of `unlock`.

Left: nothing of this design.

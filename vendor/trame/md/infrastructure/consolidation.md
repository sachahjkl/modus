# Trame across the suite

The toolkit and its tools share one procedure index. A check per module
misses copies made across rendering backends or between a tool and its
library. Compare parsed bodies with Formula's own duplicate detector.
Keep the index across tracked sources and release each syntax tree after
the file. Keep platform entry points separate when their contracts differ.

For two desktop downloads, the browser profiles belong to site. Each program names the expected
archive suffixes and the phone default independently of the generated page. Reading the default
from the page hides an accidental reversal. For logos, paint clips a centred stroke to the filled
path. The program chooses the inside width in path units so the silhouette keeps its size.

This is the design behind the [roadmap](../../../ROADMAP.md). The numbers identify the original 24 items.
The component inventory is a separate part of the review. Do not hide it under project generation.

**Reading the examples.** “Existing” names a call or command in the repository. Formula fragments omit surrounding
application types and imports. “Proposed” describes a design to test, not a symbol to import. Text traces give test
inputs and expected outcomes, not measurements or claims about a release. The repository and tests determine what ships.

## Delivery order and boundaries

| Start with | What unblocks the next step | Evidence before removing local code |
|---|---|---|
| 1, 2, 3 | Resolve actions and live records independently of the box tree. | Tower Statistics and Classeur Preview work through every entry point. |
| 12, 14, 15 | Explain a wrong result and expose the same failure to tests. | A translated label identifies the limiting parent and gets a small regression fixture. |
| 21, 22 | Pin inputs and test the exact candidate before publishing it. | A broken application prevents a tag. A concurrent edit survives the check. |
| 4, 5 | Reduce invalid option combinations and express ownership in Formula. | Compile good and bad callers. Migrate the suite before deleting any old option. |
| 19, 9, 10 | Separate consumers, shared work and operations that outlive a view. | Complete a stale search after closing its owner. Keep a file copy alive across the same close. |
| 13, 17, 18 | Replay the event order and account for work by phase. | Reproduce the race without a network. Pointer movement visits only the visible rows. |
| 8, 20, 11 | Give each operation a keyboard route, a focus destination and an accessible result. | Complete the same task by pointer, keyboard and screen reader. |
| 6, 7 | Reuse the view state machine for recovery and layout changes. | Restore a saved stack during a live edit after disconnecting a monitor. |
| Components, 16 | Extract reusable behavior from two callers. | Build the catalogue and its copied examples from the same source. |
| 23, 24 | Generate a clean project and migrate existing callers to the same API. | Build offline, check the diff, run consumer tests, then require an empty second diff. |

These are dependencies, not serial queues. During a release check, keep its HEAD fixed and develop independent
changes in a separate checkout. The release tool checks the original revisions again before writing.

Trame owns routing, layout, widget state, job lifetimes and shared test fixtures. An application owns document data,
permissions, translated words and when a command can free data. Formula owns language contracts and dependency
resolution. Distribution consumes a tested tag. Do not put an application's command enum, panel names or retry policy in Trame.

## Commands and state

### 1. One action across every entry point

**Existing:** [command set](../../ui/command_set.fm), [command intent](../features/commands.md),
[command tests](../../../tests/commands/commands_test.fm). Tower uses `session.stats` in `src/commands.fm`,
`src/chrome.fm` and `src/media_test.fm`. Classeur routes keys in `src/commands.fm`.

```formula
// During setup. The owner keeps the table alive until replacement or destruction.
actions := ui.Command_Set(App){app = app, state = command_state, run = run_command}
errors := ui.command_set_table(&actions, commands)

// Each surface asks the same set. The toolbar can show live figures.
_ = ui.toolbar_command(&actions, "session.stats", {label = figures, words = true})
_ = ui.menu_command(&actions, "session.stats", "Statistics")
_ = ui.command_key(&actions, "session.stats")
ui.command_palette(&actions, &palette)
if choice, ok := ui.palette_chosen(&palette); ok {
    _ = ui.command_choice(&actions, &palette, choice)
}
```

The application checks `errors` before exposing a new table. Reject `session..stats`, `.stats`, `stats.` and duplicates.
A failed replacement leaves the old table usable. A plug-in can register `team.review.copy_link` without changing
Trame. Dots organize names. They do not create submenus, grant permissions or identify the focused scope.
An internal enum can index the current table. Never persist its ordinal or keep it in a delayed choice.

`state(app, index)` supplies `hidden`, `checked`, `disabled`, `reason` and `detail`. A reason blocks execution.
A hidden entry claims no shortcut. The visible toolbar can show token counts. Overflow must retain those counts
without replacing the action's accessible title. Form commands use `initial`, `choices` and `submit`. Store option
values, not their translated labels. Recheck the command when the user submits the form.

**Failure to reproduce.** Open the palette on session A. Insert a plug-in command before Statistics. Remove A.
Accept the old choice. Resolve the ID in the new table and check live state. Neither the new row nor a dead session
receives a command. Repeat with A still open. One activation queues one action. Tower drains its queue after the
frame because a handler can free the current view. Classeur can dispatch directly. Keep its numbered tab keys local.

The command migration recognises an append only when the caller explicitly discards its result.
If the caller handles the error, rewriting the dispatch can change the recovery path.

### 2. Identity belongs to the record

**Existing:** [key encoding](../../ui/key.fm), [builder](../../ui/state.fm), [Designer layers](../../../examples/designer/app/main.fm).
Use the parent key, a stable row name and the record number. Keep the edit buffer on that record.

```formula
if ui.parent(ui.build_box({}, "Layer###layer", record_id = u64(node.id))) {
    ui.line_edit("###name", &node.name)
    _ = ui.button("close", close_label)
}
```

`Layer###layer` and `Calque###layer` share an identity. A translated button label is separate from `close`.
Record zero is valid. An absent record number is different from zero. Encode the type and length of each segment.
The paths `ab/c`, `a/bc`, the literal `abc`, text `42`, the number 42 and an anonymous position must stay distinct.
Do not persist hash values. Tests and saved preferences refer to stable names.

**Fixture:** select `zero` in record 0. Reverse records 0 and 1, translate the labels, then type `X`.
The same key keeps focus. Record 0 now contains `X`; record 1 still contains `one`. Repeat with a row number
equal to the anonymous-child salt. For two declarations of the same key, report the first and second application
locations, not the wrapper in `widgets.fm`. A debug collision suffix cannot become the record's saved identity.

### 3. Logical state before geometry

**Existing:** [view queries](../../ui/views.fm), [transition tests](../../../tests/views/view_info_test.fm).
Read intent from the view machine and geometry from the completed layout. Never infer “closed” from a missing box.

```formula
info, open := ui.view_info(&app.views, "report", instance)
if ui.toolbar_tool("report", {label = title, words = true, on = open && info.active}) {
    result := ui.view_toggle(&app.views, "report", app, instance, owner)
    if result == .Opened { load_report(app, instance) }
}
```

| Question | Authority | During a move from Left to Right |
|---|---|---|
| Is the document open? | Logical record | Yes, even before either stack builds. |
| Where did the command place it? | Destination presentation and place | Right. The menu and toolbar agree immediately. |
| Where can I draw the old body? | Last built place and rectangle | Left until the destination settles. |
| Who receives a key? | Active tab, focused descendant and active native window | The covered tab cannot keep its shortcut. |
| Is the transition finished? | View machine and animation | Completion does not reopen the document. |

**Trace:** open A, open B in the same stack, focus B's editor, then raise A from the toolbar before the dock.
Expect `.Raised`, no second load, A checked and B unfocused. Check `view_info`, `view_has_focus` and `views_focus`
both before and after the body. Toggle A again: `.Closed`. For a move, use the destination for queries.
`view_panel_place` deliberately returns the previous place while drawing a moving panel. Do not use it to answer
a command. An inactive external window fails the focus check even when its last field still has a focus key.

### 4. Options by role

[Docking](../../../examples/docking/main.fm) registers separate panel, dialog and floating options.
The old minimum described both a collapse threshold and a resizing limit. Give each constraint its own name.

```text
Migration input: home=.Panel, home_place={edge=.Left}, extent_em=16, min_width_em=10,
          rail_em=3, panel_header=.Menu, width_em=30, resizable=true
Registration:
  home = .Panel
  panel = {place={edge=.Left}, extent_em=16, fold_below_em=10, rail_em=3,
           header=.Menu, tabs_always=false}
  dialog = {width_em=30, min_width_em=10, resizable=true}
  floating = {edge=.Right}
```

Keep title, icon and home on the kind. `first` chooses the first presentation, not the destination of Reattach.
A remembered user placement wins over `first`. A split in a saved workspace wins for that switch. Avoid two
sources for the same extent. Reject a positive fraction together with a positive fixed extent. Distinguish an
absent fold threshold from an explicit policy that forbids folding.

**Hard case:** narrow a 16 em left panel below 10 em, expand its rail, float it, then return it home. Resizing
the dialog must not change the rail. Test zero defaults, a lone `.Menu` header, `.Hover`, `.Always`, a forced
terminal tab strip, a fractional bottom panel and a first opening in a detached window. Inventory all `View_Options`
literals, variables and helper constructors before editing. A computed minimum shared by two roles needs review.

#### Typed preference pilot

Use Formula's typed field notes for a static boolean preference. Check the descriptor once with
`#run ui.toggle_spec`. Access the original field with typed `#fields` expansion. Avoid offsets and pointer casts.
The source span describes the declaring type. The catalogue records the line of the label itself.
Recognise the imported toolkit path, including an alias. Ignore ordinary struct literals and unrelated modules.

```formula
Editor_Prefs :: struct {
    @(ui.Toggle{label = "Show line numbers"})
    line_numbers: bool,
}
```

Give the binding the preference key `editor.line_numbers`, the widget ID `line_numbers` and the command ID
`editor.lines.toggle`. The label supplies none of those IDs. A label change must preserve the setting,
focus and key binding. Keep explicit registration for plug-ins and values discovered at runtime.

Generate a descriptor from the checked field, not a second preferences store. Bind the existing boolean and use
the normal change handler. The descriptor carries the English label, optional translator context, declaring
domain and declaration source location. Extract the key into the declaring application's catalogue.
Resolve it on each display, even when Trame builds the control. A caller location inside the generated widget
selects the wrong domain. Do not retain a translated string across a language switch.

### 5. Formula contracts at the call site

**Typed note gate for item 4.** Fidget binds its existing status bar to the descriptor. Keep
`status_bar`, `###st_status` and `view.status` independent. A menu and the settings switch use the same label.
The [catalogue extractor](../../toolbox/i18n.fm) reads the imported type's literal label and translator context.

1. Read the typed note with `field_note(field, Toggle)`. Reject a non-boolean field at the declaration.
   Use `field.location` for the diagnostic. Keep the type span for the translation domain.
2. Verify the source span and resolve the declaring domain before generating the binding. Test an import alias.
3. Extract both fixture labels. Ignore a different module's unrelated type named Toggle. Preserve translator context.
4. Give the toolkit and application different French translations for the same key. Render through a toolkit helper.
   Expect the application's words. Switch to English and back without recreating the control.
5. Remove the translation from both catalogues. Expect the English label. Change only that label and recheck all three IDs.

Only after these tests pass, reuse the descriptor in the property grid, Designer and the component catalogue.

Positive builders declare `@(scoped)`. Formula checks the resolved symbol. The expanded `defer` still closes the scope.
Keep the Trame lint until Formula rejects the same bad programs across the application suite.
Match a qualified call against the imported package, including explicit aliases. Classeur's `fs.parent`
returns a path. Only `ui.parent` starts a scope. A shared spelling cannot establish a contract.
The right-hand examples below describe required diagnostics, not existing language attributes.

```formula
if ui.parent(page) {
    ui.label(title)
}
```

| Negative fixture | Reason to reject it | Positive control |
|---|---|---|
| `if !ui.parent(page) { return }` followed by siblings | Deferred cleanup belongs to the wrong lexical scope. | Put the children inside the positive block. |
| `if hovered && ui.tooltip() { ... }` | The short-circuit expression can close the scope before its body. | Nest the positive scope inside the hover test. |
| Copy a live owning surface, then destroy both copies. | Two owners release one allocation. | Borrow it or transfer ownership once. |
| Return early with an owned resource still live. | An exit path omits cleanup. | Register cleanup immediately after acquisition. |
| Keep `fmt.temp` text in a retained row. | The next temporary reset invalidates it. | Clone into the row owner's allocator. |
| Call a helper that performs `stat` from a build callback. | The prohibition crosses the helper boundary. | Run the helper on a worker and post a result. |
| Build a widget before a state is active. | The builder has no valid context. | Pass the owner or enter a build. |

Verify each negative case in debug and release. Require the diagnostic at the caller and a note on the contract.
For dynamic dispatch, check at runtime and include the actual callback. Keep a separate execution test with two
early returns and a normal return: cleanup runs once on every path. The historical `defer` failure produced 2
instead of 21. A successful type check alone did not catch it.

**Resource boundary.** A decoded QR payload owns its bytes. Return the local to transfer
ownership, or release it even on a failed decode (the empty payload is safe to destroy). A catalogue
entry keeps its key and context across frames. The loader copies them into the language arena.

A local `render.Surface` owns the window resources only after `surface_init` succeeds. The renderer is
borrowed. Formula follows the surface address in the second argument and accepts a deferred block that
always calls `surface_destroy`. A failed acquisition needs no cleanup. A successful `surface_adopt`
empties the surface, but failure preserves it. Keep the deferred destroy in both cases: it accepts an
empty surface. An unconditional release contract on adoption would hide leaks on failure.
Formula checks direct locals. The host still manages its surface fields across callbacks.

**Build callbacks.**
Formula scopes effects to a procedure. Returning from `begin_build` cannot supply active state to its caller.
Host, Session and examples with their own event loop use `ui.build_frame` for the same callback boundary.
Keep event polling, parameter selection and rendering outside that boundary.
The callback borrows the state until it returns.
Keep the separate calls for tests of the low-level state machine. All widgets that create boxes
inherit the active requirement, including a plain label. A manual pair cannot satisfy it.
`end_build` builds dialogs, toasts and menus after the active callback returns. Give those builders a
second active scope. This keeps the same contract for a box in a page and a box in a dialog.
Layout and native placement run outside both scopes.
An effect flag cannot identify the current window. Trame still owns the state pointer and its lifetime.

#### Overlay dependencies

The two active scopes must also stay nonblocking. Checking only the content callback misses work in
`build_overlays`. Even a warm font cache takes a mutex when the reader releases its shared lock.
Keep text measurements private to the frame owner. Resolve faces and icons before the callback.
Matched labels have one face and no links. Use the same rich drawing data for their colors,
but measure their runs with the ready face. They need no font lookup or link hit testing.
Include the font epoch in wrap and elision keys so that completed measurements invalidate provisional lines.
Drawing runs after the frame submits its requests. Its exact cuts must not reuse provisional cuts.
Close the task mailbox and drop queued replies before joining font jobs at destruction.
Only a caller that owns both windows can supply the source of shared face IDs at initialization.
The thread's last selected state can belong to a previous session whose storage has expired.
A timeout cannot transfer ownership: a worker can still read the state or the caller's fonts.
Keep layout warnings with duplicate widget IDs in window state. The existing `Toolkit.warnings`
reader can retrieve them on demand. A second copy on stderr can stall the frame on a full pipe.
Use `panic` at each invalid state access. It already calls the assertion hook with the failing location.
Publish view dimensions and chooser tasks to workers through bounded queues.
One idle worker checks the submission ring. Before it runs work, it passes that duty to another idle worker.
Otherwise a slow first request can strand later work, or every idle worker wakes for the same empty ring.
Each Kept instance owns its numeric values. Attach its file to the store queue at load time.
With no file, the owner updates the in-memory entries directly. No worker shares them.
If a queue is full, keep the pending request on its owner. Never wait for space in a frame.

Setup admits one job at a time. A refusal leaves the dialog usable with its last facts.
The worker publishes the result before waking the window through a counted link. It cannot
touch the job after publication: a frame can collect it before the wake reaches the window.
Only dialog destruction waits for an outstanding job.

Clipboard, window placement and capture requests need the backend owner. The frame reads completed results.
Polling a capture must never flush a command buffer or wait for a GPU fence.
Initialize the shared sRGB tables before returning a renderer, including the CPU stage.
A translucent upload must not contend with another renderer on the first frame.
Start the system theme watch before the first frame. A frame reads the published preference and serial.
An uninitialized cache uses the platform default instead of opening the registry or contacting the portal.
Check both cold and warm caches on Linux and Windows. Fixing one reported path can reveal another
through the same builder, including native calls from a dialog header.

## Interaction

### 6. Panel discovery and recovery

**Existing:** `View_Options.panel.header` offers `.Menu`, `.Hover` and `.Always`. `views_commands` lists moves
for open views. It cannot discover a closed panel. Keep a catalogue of the application's panel commands even
when no record exists. Bind both View → Panels and the palette to this catalogue. Build per-instance moves
from live records. A context menu on an invisible header is never the only entry point.

```formula
// In the View menu. The application owns the words and command IDs.
_ = ui.menu_command(&actions, "session.stats", "Statistics")
_ = ui.menu_command(&actions, "swarm.panel", "Swarm")
// In the command handlers:
ui.views_lock_drag(&app.views, locked)
restored := ui.views_recover_windows(&app.views)
ui.views_space_reset(&app.views, "")
```

These are three separate actions. Lock prevents new tab and header drags. A drag already holding capture
still receives release or Escape. Native captions, explicit menu moves and resizing stay available.
Recovery reattaches detached views to their declared homes. It keeps their sizes, forgets inaccessible
positions and returns the count. Reset also discards a space's user splits, spans and shares.

**First-use hint:** after the first successful detach, Docking offers “Bring back” in a notification. Record
acknowledgement in application preferences. A refused window does not consume the hint. The main window keeps
a permanent recovery command. Avoid a permanent explanatory row in each panel.

**Fixture:** detach a dialog at `(12000, 8000)`. Remove that display, lock dragging, then recover twice from
the main window. Expect `1`, then `0`. The backend retires the native window later. Its close must not write
the old position back or answer the dialog. Repeat without global coordinates. See
[external window tests](../../../tests/views/external_test.fm) and [Fidget's menu](../../../examples/fidget/shell.fm).

### 7. Named workspaces

[Design](../features/views.md#named-workspaces) and [Docking example](../../../examples/docking/main.fm).
A workspace describes presentation. The application decides which document models to open and which tools
a preset needs. Switching a layout cannot discard an unsaved buffer or manufacture a closed document.

```formula
// Save at the user's request. The Views store persists names when views_init has a path.
saved := ui.views_workspace_save(&app.views, "Review")
names := ui.views_workspace_names(&app.views)
// Restore document models first. Apply before building the dock.
applied := ui.views_workspace_apply(&app.views, "Review")
ui.views_workspace_remove(&app.views, "Old layout")
```

Tower exposes `workspace.save`, `workspace.restore` and `workspace.remove` in the command palette.
These examples are user layouts. The application does not prescribe names or open documents on restore.

| Example Tower layout | Main content | Other views | What persists across switches |
|---|---|---|---|
| Conversation | Selected conversation | Tools hidden | Session ID and scroll anchor |
| Development | Same conversation | Terminal below at 30% | Running process and selection |
| Supervision | Swarm graph | Statistics at right | Selected node and session |
| Review | Conversation and diff | Diff in a second stack or window | File, revision and selected hunk |

One store entry holds the saved spaces and views. A space owns fold state, spans, axis, shares and maximisation.
A view owns its kind, complete instance name, presentation, place, tab order, selection within the stack and window
geometry. Do not store box keys, model pointers, document text or transient dialogs. A view kind cannot contain
`/`. In `file/src/ui/views.fm`, only the first slash separates the kind. `file|left` + `dir/a` and `file` +
`left|dir/a` are different records. Joining both with `|` once closed the wrong file.

**Restore sequence:** validate every row, resolve live records, apply the space settings, move the records,
restore order and active tabs, then let the backend settle native windows. The last tab to settle cannot steal
selection. On systems without positions, restore size and let the compositor place the window. Save the last
chosen preset in application settings only after successful application. If the preset is gone, use normal restore.

**Acceptance:** save A and B in one stack with A selected, then split B right and save Review. Edit A, select
the draft, switch twice, quit and reopen in reverse order. Restore the first layout before the first dock build.
Verify selection during the live switch, tab order after restart and the saved split proportions. Close B, then
restore Review. B stays closed. Corrupt the final row: no earlier row applies. Test removal, unknown names,
drag in progress and an unavailable monitor. Never overwrite an existing layout on a failed save.

### 8. Keyboard routes and focus restoration

**Existing:** [splitter](../../ui/split.fm), [tree](../../ui/tree.fm), [commands](../../ui/commands.fm).
Test the actual keymap rather than assuming a US keyboard. The following table specifies behavior to cover.
A command route is sufficient when a gesture has no natural single key.

| Start | Action | Expected focus and result |
|---|---|---|
| Page editor | Cycle groups forward, then backward | Visit a visible dock, skip a folded body, return to the editor. |
| Tab B in A/B/C | Move left through a command | Order B/A/C. B stays selected and its editor keeps its selection. |
| Panel title | Open context menu from keyboard, choose Dock right | Same live panel. Focus returns to a control in it. |
| Splitter | Arrow, modified arrow, Home, End | Respect axis, step and both bounds. Store the completed size once. |
| Tree parent | Expand, enter child, collapse | Focus moves by record ID. A hidden child cannot keep the keyboard. |
| Table cell | Edit, open a completion list, press Escape twice | Close the list first, then cancel editing. Do not close the document. |
| Toolbar item | Open a menu, narrow the window, cancel | Focus the same command in overflow or the nearest surviving group. |

**Two events, one keystroke.** Classeur receives `Key_Press(Space)`, `Text(' ')`, `Key_Release(Space)`.
With an empty filter, the winning preview command consumes one leading space. Otherwise type-to-filter can close
the preview it just opened. With `Text(' ')`, `Text(' ')`, `Text('x')`, leave ` x` for the field. A disabled
command takes neither event. A focused nonempty field owns the text. Do not infer a character from a letter key.
See `space_opens_the_preview_only_once` and Classeur's `src/empty_test.fm`.

**Proposed return target:** keep `(owner, group ID, record ID, action ID)` when opening a popup. On Escape,
resolve that tuple against the current data. If a record disappeared, try its successor, then its predecessor,
then the group. Never reuse the old array index or a box pointer from the previous frame.

### 9. Loading, no content and failures

**Existing:** [empty state](../../ui/empty_state.fm). Return an action index to the caller. The application maps
it to a stable command. The widget must not own a connection or a retry loop.

```formula
picked := ui.empty_state("results", {
    title = "No matching files",
    actions = {{text = "Clear filter", intent = .Primary}},
})
if picked == 0 { _ = ui.command_run(&actions, "filter.clear") }
```

**Request model:** [request bodies](../../../docs/file-browser.md#request-bodies) use the owner's `remote.Remote`
for tickets and failures. The picker supplies the start time, previous rows and available actions.
The delay affects the indicator only. A worker starts immediately. Keep useful previous results visible during
refresh. Clear the previous failure when retry begins. Use an injected clock in tests.

| Input | Response |
|---|---|
| No document | Offer Open. Do not imply a failed search. |
| Successful query, zero matches | Keep the query and offer Clear filter. |
| Empty folder, hidden files present | Offer Show hidden files, not Retry. |
| Offline with cached results | Keep results, show their age and offer reconnect. |
| Access denied | Explain which resource is unavailable. Offer an applicable permission action. |
| Service failure | Show a short message, optional technical details and Retry if supported. |

**Trace:** with a fixture delay of 150 ms, complete request 8 at 30 ms. No spinner appears. Request 9 fails
after the indicator appears. Retry as 10. A late error for 9 must not replace the results of 10. Losing the
view invalidates the subscription, not another view's request for the same query. See item 19.

### 10. Operations that outlive a view

**Model:** the application owns a [registry](../../../docs/tasks.md#operations). Views look up an operation by ID. A worker
publishes progress; it never touches the list widget. Separate a user operation from each execution attempt.

The application assigns a numeric instance ID. Kinds, units and command IDs are open strings.
The registry issues a fresh serial even when an evicted ID returns. Only the owner accepts updates.
Only the first accepted terminal transition triggers an announcement. A view reads the result without consuming it.
Keep active operations outside the history limit. Evict by completion order, never by start time.
Retry replaces a failed or cancelled attempt. Retain the application's execution plan outside the registry:
the toolkit cannot decide which partial outputs are safe to reuse.

```text
copy:42 / attempt 1    queued → running(35/100 files) → cancel requested → cancelled
copy:42 / attempt 2    queued → running(unknown total) → failed(destination full)
copy:42 / attempt 3    queued → running(65/65 remaining) → succeeded
```

Record `id`, `attempt`, `kind`, `phase`, completed and optional total, unit, short status, optional details,
and supported command IDs. Unknown total is not zero percent. Show Cancel only while cancellation is supported.
A cancellation request is not confirmation. A worker that committed the output before cancellation reports success.
Retain one bounded recent result per operation. Retry creates a new attempt; late progress from attempt 1 cannot
change attempt 3. A retry of a partial copy must verify existing files before skipping them.

**Adoption:** Classeur copies, Tower downloads and indexing, Galerie imports, Cliché encoding, Atelier exports,
installation and application updates. Start with a copy and an encode. Close the initiating panel, reopen the
centre and cancel from there. Both views must show the same result. Disable cancellation during an irreversible
commit. Announce terminal state once, even with two subscribers.

### 11. Small interactions with explicit exit rules

| Interaction | Implementation contract | Regression |
|---|---|---|
| Edge scrolling | Derive velocity from distance to the viewport edge. Stop on leave, drop, Escape or lost capture. | Hold at the bottom, move back to centre, release. No further scroll. |
| Spring-open folders | Track which ancestors this drag opened. Keep a user-opened ancestor. | Hover A, cross B, cancel. Close only temporary branches. |
| Rejected paste | Give a local reason. Preserve selection and undo state. | Paste an invalid value, then type a legal one. One undo restores the old value. |
| Menu shortcut | Read the current binding from the command set. | Rebind while the menu is closed. Reopen toolbar overflow and the menu. Both show the new key. |
| Disabled action | Use the same reason for tooltip, keyboard help and accessibility. | Change the selection while the popup is open. Recheck on activation. |
| Notification undo | Bind an undo token to the completed edit, not the current selection. | Delete A, select B, undo the notification. Restore A without editing B. |
| Reading position | Anchor by record and pixel offset, not scrollbar fraction. | Prepend 100 rows above a partially visible line. It stays at the same offset. |
| Focus after deletion | Choose next, previous, then the empty-state action. | Delete the last row with the keyboard. The next Tab reaches a real control. |

Use [the existing announcer](../../ui/announce.fm) for feedback. The undo command must check that its token is
still valid after an unrelated edit. A temporary folder's delayed expansion uses the drag generation from item 19.

## Development tools

### 12. Explain a layout from the selected box to the root

**Existing:** [DevTools handler](../../devtools/devtools.fm), [CLI examples](../../../docs/devtools.md).
Select a live box or run `./build/trame cdp layout --name nav3` against the attached application.
`Toolkit.explainLayout` reports the build and a child-first path. Read both axes. Preserve the difference
between a size preference, the measured request and the resolved rectangle.

```text
Illustrative path, logical pixels
box              width request   resolved    minimum    cause
save_label       text 176        112          0         constrainedBy=tools
tools            fill            144          0         16 padding on each side
sidebar          fixed 144       144        144         user-selected extent
```

**Diagnosis:** the translation requires 176. The parent provides 144 minus 32. The deficit is 64.
A wider text request alone does not fix it. Offer wrapping, a larger minimum or a different toolbar layout.
Repeat at double DPI. The logical deficit must stay 64. `constrainedBy` identifies an immediate constraint,
not necessarily the initial cause. Follow the path until the first decision the caller can change.

**Frozen inspector:** use [Toolkit.freezeLayout](../../../docs/devtools.md#frozen-layout) on a live key
or a finding from that build. Navigate the stored nodes with `Toolkit.frozenLayout` after removal.
Use `Toolkit.explainLayout` for a fresh lookup. Missing measurements stay null.

### 13. Record a failure and turn it into a regression

**Existing:** [recorder](../../devtools/record.fm), [player](../../cdp/script.fm).
`./build/trame cdp record steps.txt` records until Enter. `./build/trame cdp play steps.txt` replays.
Prefer a named target. Keep coordinates for a drag or an unnamed target. Drop actual text before buffering.
Only injected events with explicit `syntheticText` consent can supply fixture text.

```text
click filter
input-omitted
click confirm
```

The player stops at the marker. It must not confirm an empty value. One burst produces one marker.
An omitted character must not survive in a parallel key description. Screenshots, labels, filenames and
task payloads can reveal data separately. Keep pictures separate and make a fixture from synthetic data.

Keep capture folders stable across compiler builds. A nested anonymous callback belongs to the enclosing
test. Its compiler-generated suffix changes when unrelated source lines move.

**[Session replay](../../testkit/session/replay.fm):** record semantic events at the application's dispatch boundary.
The last 128 events keep sequence, session time, kind and two synthetic numbers: owner and stable ID.
An overwritten prefix makes the window diagnostic only. Never guess the initial state or skip an omitted input.
Keep labels, paths, text, pictures and reply bodies out of the ring and the divergence result.

Replay relative to the first event on the session clock. Sequence breaks ties within a frame.
The application adapter checks the exact target and applies each step. A request reserves one fixture by
owner and request ID. Only its completion runs the fixture, once, on the test thread. The adapter can check
the result in the next step. This separates reply availability from delivery without a worker or network call.
Stop before the first invalid delivery. An assertion can end a prefix with requests still pending.

```text
0  owner=main    open report/a             expect active=a
1  owner=main    request search:1          hold
2  owner=main    open report/b             expect focused(a)=false before dock
3  owner=main    request search:2          complete 2 then 1
4  owner=main    close report/b            expect no delivery into b after close
```

Minimise a failing trace to its first wrong assertion. Keep the synthetic sequence in the owning test package.
Run it twice with different worker schedules. An unexpected target, missing fixture or unmatched completion
must identify the first divergent event instead of clicking a nearby control.

### 14. One diagnostic model for the overlay and tests

**Existing:** duplicate IDs report two caller locations. The layout path identifies ellipsis.
[Finding](../../ui/findings.fm): `(rule, severity, build, key_path, source, related_source, observed, expected, evidence)`.
Use stable rule IDs. A translated explanation is not a test identifier.

| Rule | Evidence to collect | Case that must stay quiet |
|---|---|---|
| `id.duplicate` | Both callers and full scoped path | Same child ID under distinct records |
| `text.clipped` | Measured extent, visible rect, ellipsis policy | An intentional one-line filename with full accessible text |
| `layout.overflow` | Child and effective clip after scrolling | A virtual row outside the viewport |
| `layout.gap` | Neighbour edges, padding and declared gap | A spacer that absorbs remaining space |
| `input.occluded` | Hit-test winner at usable points | A decorative overlay that passes input through |
| `input.target` | Effective target in logical units and profile minimum | A small glyph inside a sufficiently large hit target |
| `keyboard.unreachable` | Focus traversal and equivalent command | A pointer ornament with no independent action |
| `a11y.name` | Role, computed name and associations | A labelled icon button with no visible text |
| `colour.contrast` | Composited foreground and background, theme and threshold | Unknown image backdrop, reported as unmeasured |

Deduplicate by rule and stable key within the build. Selecting a finding opens item 12 at the same build.
Allow a local exception with a reason. Do not suppress every clipped label because the file list uses ellipsis.

### 15. A matrix of geometry and behavior

The [geometry matrix](../../../tests/geometry_matrix/matrix_test.fm) checks pair coverage across eight axes.
Its 27 generated cases cannot replace the three named regressions. Keep their identifiers stable for replay.
Use the same model for normal tests, the catalogue and screenshots. Generate pairwise cases for routine checks.
Keep known worst combinations as explicit cases, even if a pairwise generator drops them.

```text
fixture       size       scale  density  language    font  theme          motion
stats         1280×800   1.0    normal   en          1.0   light          system
stats          640×480   1.5    compact  fr-long     1.5   dark           reduced
file-actions   800×600   2.0    touch    pseudo-2x   2.0   high-contrast  reduced
```

At narrow width, Statistics can move into overflow. Require exactly one reachable action, current counters,
the same checked state, a useful name and no accidental overlap. Activate by key, then by pointer. A reduced-motion
fixture must reach the same final state without waiting for an animation. Rerun a failure from the case ID and
seed. Save the failed frame, geometry, focus path, diagnostic IDs and input sequence. Reserve pixel comparisons
for rendering requirements such as clipping a rounded corner or drawing a focus ring.

### 16. One catalogue entry feeds Showcase, Designer and documentation

The [catalogue](../../../examples/catalogue/catalogue.fm) owns one active example at a time.
The [integration test](../../../tests/examples/catalogue_test.fm) checks its exported source and advertised action.
Use this record when adding a split button:

```text
id: controls.split_button
source: one compiled Formula example
controls: label, primary_enabled, menu_enabled, width
states: idle, hover, keyboard focus, menu open, disabled, busy
keys: Tab, Enter, menu key, Escape
accessibility: two named actions, expanded state, return target
stress: translated label twice as long; menu disappears while open
```

Give each entry a setup, build and teardown. Reset destroys owned state. Editing a control rebuilds the same
example that Copy source exports. Designer edits declared parameters. Showcase runs the example. Documentation
extracts the same source span. Do not keep a second hand-written string of code that can drift.

**First entries:** a text command button, a field with validation, a dock with two instances, then the three
priority components below. For each, include when to use it and one unsuitable case. Compile the exported
snippet in a clean fixture, exercise all states in item 15 and compare the accessible actions with the entry.
Fail if the example references an undeclared global or a private Showcase helper.

## Runtime

### 17. Account for a blocked frame

Count a clipboard read only when it can reach the system. An offscreen session reads its own in-memory
store. Counting that branch hides real waits among failures from ordinary copy and paste tests.

**Example report.** These numbers are an arithmetic fixture, not a benchmark. Exclusive phases add up to
wall time. A nested call is attributed to its parent and must not be added twice.

```text
Frame 1842                                      24.7 ms
  application                                   18.0 ms
    blocked: os.stat at src/sidebar.fm:142        8.3 ms  included above
  layout                                          1.2 ms
  text                                            2.1 ms
  rendering                                       3.4 ms
  GPU wait                                        0.0 ms
  temporary allocations                         148 KiB  62 calls
```

The first repair is to move file metadata collection to a worker and publish an immutable row snapshot.
Do not cache a `stat` in the frame and still perform it on the next miss. Distinguish application CPU, toolkit CPU,
system wait and GPU wait. Give nested scopes exclusive and inclusive durations. Record allocation counts and bytes
separately. A missing GPU timestamp means unknown, not zero. Keep a bounded per-window trace and export off-thread.

**Test:** inject a fake clock and nested spans. Assert the total, source and single attribution. A debug-only,
opt-in stalled fixture checks actual instrumentation. Normal CI must not depend on scheduler delays. Cross-link
the offending widget to item 12 and a forbidden call to item 5.

Capture the build and active parent key when a span opens. A frame can build twice.
The last submitted widget can be a sibling, so never guess from it. Keep the call site from the blocking
check (item 5) and use the build and key to find the parent in the inspector (item 12).
Copy values only. A worker can export a trace after the window closes.
Sum exclusive driver waits up the span tree. Only an observed wait establishes a value, even at zero ticks.
GPU execution timestamps belong to a separate clock.

### 18. A million rows with a small viewport

**Existing:** [virtual list](../../ui/vlist.fm), [tree](../../ui/tree.fm), [staged uploads](../features/staged-upload.md).
Keep an indexed visible order. Recompute it when data, sorting, expansion or filtering changes, off the interface
thread. Publish one generation. Resolve a viewport by range, not by walking every row to discover visibility.

```text
1,000,000 records; viewport rows [500000, 500040); overscan 4 on each side
steady pointer move: at most 48 row builds; 0 full filters; 0 sorts; 0 new image decodes
change one visible label: invalidate that measurement and affected ancestors, not a million entries
collapse an ancestor above the viewport: retain the first surviving anchor and its pixel offset
```

Count builds, lookups, text measurements, accessibility changes, temporary allocations and upload bytes.
Run a small and a million-row model with the same visible range. The count of visible builds must not grow with
total rows. A logarithmic index lookup is acceptable. A pass over all records in a frame is not.

Cache text by content revision, font, scale, shaping options and wrap width. Hover colour does not change shaping.
Decode and stage a large image off-thread. Submit bounded uploads, retire buffers after their fence, and cancel
off-screen work before decoding more. A newer image revision cannot receive an older upload. Accessibility sees
stable node IDs and changed ranges, not a replacement tree on every mouse move.

### 19. Tasks owned by views, shared by request

**Existing:** [ui.task](../../ui/tasks.fm) runs work on the pool, posts `done` to a state and uses `lost` if
delivery fails. A live window alone does not prove that the original document or query is still current.

```formula
ui.task(owner, read_metadata, apply_metadata, request, release_unclaimed)
```

**Existing on master:** [latest reads](../../../docs/tasks.md#replace-a-read-without-waiting) use a fresh ticket
for each request. Designer owns a slot for opening projects. A view owns a slot per purpose until it closes.

```formula
// Designer: a later open invalidates an earlier reply, even after it reached the queue.
ui.task_latest(&app.main.state, &app.project_read, work, done, job, load_project_job_free, urgent = true)
// At shutdown, before freeing the project:
ui.task_cancel(&app.project_read)

// In a view, on a change of input:
ui.view_task_latest(v, "preview", decode, show_preview, request, release_preview)
```

The [queue test](../../../tests/post/task_test.fm) holds the first reply until the second request starts.
The [view test](../../../tests/views/requests_test.fm) closes and reopens the same instance with two purposes.
Both old replies go to disposal. Both new replies reach the owner. The ticket does not stop running work.

**Sharing across slots:** [shared reads](../../../docs/tasks.md#share-a-read-between-views) use one registry per
owner state. A work key includes resource, revision,
parameters and the data-access context. Never share results across distinct accounts merely because the URL matches.

```text
A/preview #1 asks for X            start X once
B/preview #1 asks for X            attach B; promote X if B is visible
A/preview #2 asks for Y            detach A from X; B still needs X
close B                            request cancellation of X
reopen B with the same text ID     allocate a new incarnation
finish Y, then X                   deliver Y to A once; release X once; never deliver to the new B
```

Separate worker ownership from subscriptions. Only the last subscriber can cancel shared work. Completion already
in the post queue must still validate owner and generation at delivery. Cancellation is cooperative. A lost answer
must release every owned buffer even if its window no longer exists. Never capture a temporary string, a frame
box or a pointer to a movable row. Copy request inputs before dispatch.

**Priority rule:** visible work outranks speculative work. Promote an existing request rather than enqueueing
a duplicate. Bound concurrency and age background requests to avoid starvation. Test with held completions and
explicit worker gates. Count starts, deliveries, releases and cancellations. Use Classeur previews and Tower
searches as independent callers before moving counters out of either application.

### 20. Accessible text and asynchronous changes

**Bridge contract:** expose stable node IDs, name, role, bounds, states, actions, text ranges,
caret and selection. Produce immutable snapshots. A bridge request cannot traverse a live box tree on another
thread. Return only the changed subtree and text ranges. Remove the node before freeing the owner's text.

```text
text = Aé🙂B
UTF-8 byte boundaries       0 1 3 7 8
Unicode scalar boundaries   0 1 2 3 4
UTF-16 code-unit boundaries 0 1 2 4 5
selection é🙂               bytes [1,7), scalars [1,3), UTF-16 [1,4)
```

Translate offsets at the platform boundary. Do not split a code point or return password contents. Add a combining
mark and verify caret navigation by grapheme. Test a reversed selection, a removed node and a range request that
arrives after an edit. The Linux AT-SPI bridge must support text retrieval and selection changes, not just names.

The [AT-SPI integration test](../../../tests/linux_desktop/atspi/main_linux.fm) uses a private bus and Xvfb.
Four concurrent cache reads must agree after each selection change. A removed path must reject a role query.
Keep GPU initialization out of this test. Under load it took 4.445 seconds, longer than the two-second
notification deadline. Publishing once and waiting for events also exposes a missing wakeup.

The [Orca probe](../../../tests/linux_desktop/orca/main_linux.fm) crosses two panel stacks with F6.
Select `Café 東京`, delete it and undo. Move to Export, send the same completion twice and return with Shift+F6.
Count one AT-SPI announcement and one speech message before the focus event. Orca can suppress duplicate speech.
Return to Export with F6. Report one failure twice. Require one failure announcement and one speech message.
Close Actions with Ctrl+W and require the selected editor again.
Repeat with 150% text, high contrast and no motion in the same window. The [Windows client](../../../tests/a11y/uia_test.fm)
selects graphemes [2,4) of `🙂Aé🙂B`. Require the exact selected text and UTF-8 bytes [5,12) in the editor.

**Manual acceptance:** with Orca and NVDA, open a document, read a selected range, invoke a panel action,
start an export and hear its completion once. Verify focus after closing the panel. Repeat with high contrast,
large fonts and reduced motion. A headless tree test verifies data, not what either screen reader announces.
Coalesce progress announcements. Never suppress the final failure or repeat it from every subscribed view.

## Suite dependencies

### 21. One source for each input

**Existing:** [suite inventory](../../../tools/trame/suite.fm). Use Formula for resolution, copying, pinning and
hashing. Trame joins that inventory to the application checkout and Nix inputs. A status query must work offline.

```sh
# In an empty pilot project, not over an existing submodule:
formula vendor add trame github:sachahjkl/trame@v0.392.0
formula vendor list
formula vendor check

# From Trame:
./build/trame suite ../tower ../classeur
```

`vendor.vendor_list` shortens commits to seven characters. Display a prefix only after comparing the full
revisions from `vendor.pins_load_file` and `vendor.pins_find`. Print the tree with `vendor.pins_format_hash`.
Never parse a human-readable table. A verified vendored copy without a Nix lock is distinct from an unreadable
lock. Report two owners even when both point to the same commit.

| Fixture | Report | Safe next action |
|---|---|---|
| Checkout absent, no vendor input | `missing checkout` | Initialise the declared source. |
| Checkout A, lock B | `lock differs from checkout` | Resolve the intended revision before preparing an update. |
| Verified vendor A, lock B | `lock differs from vendor` | Fix the owner of the input, then regenerate the lock. |
| Vendor A plus checkout A | `both vendor and checkout` | Choose one source. Do not select by search order. |
| Modified copy of target A | Integrity failure | Preserve local changes. Never report a match from the revision alone. |
| Inputs agree, no tests for this pair | `match` or `vendor match` | Tests remain unknown. |

The toolkit directory is a source input. It can be a read-only Nix store path. Build the helper,
libraries, stamps, Cargo targets and Zig workspace under the consuming project's build directory.
The source root still selects the crate hashes and release version. A cached library in another
project cannot satisfy the current link. Test with a source tree that has no build directory.

**Reproduction that a content hash missed:** two copies of Trame `v0.392.0` had identical BLAKE3 content.
One stored `build.sh` as `0644` instead of `0755`. Nix gave them different NAR hashes. Formula `7ad8f9c6`
preserves the mode on a fresh add. Check `stat -c %a vendor/trame/build.sh` and compare `nix hash path`
on the vendor tree and the unpacked GitHub source. A valid content hash does not repair an old copy's modes.
Use a fresh disposable tree to retest. Never discard an application developer's modified copy.

On Unix, compare each vendored file's user execute bit to the release tree before reporting a match.
Read NUL-delimited paths from the local tag. Check both directions: an executable source file changes
the NAR too. Windows has no equivalent Unix mode. The comparison never repairs the copy.

**Proposed update view** (illustrative, not the current CLI output):

```text
Application   Trame source      Formula   Copy       Migration     Tests for candidate
Tower         tag A             F1        clean      adapted       passed: app T / kit A
Classeur      tag A             F1        clean      adapted       unknown: app changed
Papier        vendor B          F1        verified   required      not run
Wren          checkout B        F0        divergent  blocked       not run
```

Prepare a candidate in isolation. Update the source, regenerate the Nix input, preview API edits, run tests
and present an application-specific patch. Publish the toolkit tag first. Tower consumes tags. Application
releases and nixconfig updates follow their own successful checks. Do not treat a checkout edit as deployment.

**Exit from submodules:** prove one consumer from a clean clone and a Nix source archive. Build native libraries,
shaders, tools, tests and a package. The first pilot failed at `<toolkit>/build/trame.o`. A clean Classeur
clone now builds and tests with `TRAME` pointing at a read-only Nix source archive. Compile the application
tool with both collections from that archive. Verify package builds and transitive manifests before removing
the checkout. Resolution must follow the literal inputs inside Modus's nested `let`.

Formula 0.19.2 can vendor its own source. Use `compiler` as its collection name because `formula` is reserved.
In an empty project, add the compiler alone. A check must identify Modus as missing. Add the pinned Modus
revision. The next check must identify lexpkgs, even though its declaration sits inside a computed catalogue.
After adding lexpkgs, verify all three trees from the root lock. The nested lock can use an older hash format.
Do not treat matching NAR hashes as proof that the vendor tree matches the root lock.

An inventory cannot prove completeness. With Trame and the compiler present but Modus absent, both listed
copies report `ok`. Run Formula's project check before reporting a match. Keep the per-copy details and
print the missing edge so the person knows which project declared the absent dependency.

**Package check without a submodule.** Classeur at `2c826e1` accepts a vendored Trame `v0.399.0` as its Nix input.
The vendor tree and the GitHub archive have the same NAR hash. Use a fresh clone without submodules.
Use an absolute path for the override. A cache hit alone does not exercise the build.

```sh
test ! -e ext/trame/src
nix build --no-link --no-write-lock-file --override-input trame "path:$kit" .#default
nix build --rebuild --no-link --no-write-lock-file --override-input trame "path:$kit" .#default
```

### 22. Check each edge before publishing

The application builds `tools/trame` even for native packaging. The command migrator imports
`formula:checker` and `formula:ir` at compile time. The Debian release job must install the matching
compiler source alongside the binary and library, as Windows does. Version the cache key by layout.
A successful `formula --version` cannot detect a cache entry missing the checker.

**Existing:** [downstream runner](../../../tools/trame/downstream.fm), [release hook](../../../tools/trame/release.fm),
[CI](../../../.github/workflows/ci.yml). CI pins public application commits. Local release checks use the committed
heads of the selected siblings, including local commits. They answer different questions.

```sh
./build/trame downstream classeur
./build/trame downstream tower
./build/trame downstream
```

1. Capture the toolkit and **all** application heads before cloning the first consumer.
   The release hook passes the exact commit that passed CI and Pages. Read its committed Formula pin.
   Checking only after each test allows a different toolkit to pass between the two consumers.
2. Clone committed trees into disposable directories. Verify each clone against its captured head.
   When a pinned consumer predates role-specific view options, run the reviewed view rewrite in its clone.
   Print the complete patch before testing. An ambiguous site fails the check. Once the consumer migrates,
   the same step must produce no edits.
3. Replace the toolkit checkout and override the Nix input. Build the application tool against this candidate.
4. Use each application's own development shell. Tower's capture test fails in Trame's shell.
   On a push, compile the application tests and run the fast packages with `test --build-only`.
   Before a release, run both full suites locally. The fast mode belongs only to the explicit
   downstream CI command. A build result never substitutes for the release check.
5. Check every source again after the last result. A change to Classeur during Tower's test invalidates the run.
6. Require CI and Pages on the exact toolkit commit. Repeat the checks after any release merge.
7. Only then call the release writer. A failed gate must not reset or stage another person's edits.

Local execution is sequential. Independent CI jobs preserve both verdicts. Expand the matrix with bounded
concurrency, per-consumer tool names and exact input revisions. A result includes the application SHA, toolkit
SHA, Formula SHA, target and check name. Do not reuse a green result across a changed input.

**Compiler edge:** build Designer with `--target windows -O -D TRAME_DEVTOOLS=false`. Debug and type checks
missed an optimizer crash in `field_init_value_span`. In Formula's `src/ir/opt_chains.fm`, allocating a constant
on the right of an operand-table assignment could relocate the table. The comparison lost its operand.
`ssa_and_folds` later read `NO_VALUE`. Create the constant before indexing the table. The two regression
fixtures are `tests/comparison_chain_growth.fm` and `tests/vector_constant_growth.fm` in Formula. Verify the
optimized object and a native Windows link. A successful Linux build is insufficient.

**Distribution edge:** upload finished Windows archives before building Designer. A Designer failure still fails
its job. For a repair, `windows-archives` rebuilds only the archives. `windows-designer` installs the compiler
from the workflow revision, then checks out the original tag and builds that source. Verify the downloaded
binary against its SHA-256 file. Never silently rebuild a tagged program from the latest application source.

## Components and adoption

### Shared components: extract behavior before inventing names

These twelve roles are the unnumbered component section of the review. The examples below identify the integration
sites and the behavior to check there. A second use does not by itself prove keyboard or contrast coverage.
Inventory current modules first. Require two independent uses, one keyboard-only task, one high-contrast case and
one stress case before declaring an extraction complete. Return typed events rather than making a widget own files,
network requests or a document's undo history.

**First: a log view.** [The logger](../../log/log.fm) writes records. It must not depend on UI. Adapt a bounded
sequence of `(sequence, timestamp, severity, source, text)` to [virtual rows](../../ui/vlist.fm).

```text
ui.log_snapshot(input, capacity, revision, filter, order) → worker-prepared snapshot
ui.log_view(id, state, options) → Log_Action
state = filter, follow_tail, first_visible_sequence, selection
```

Socle follows build output in arrival order. Wren shows recent blocker events first and retains its six columns.
Append 10,000 lines while the user selects rows 71–74.
Do not jump to the end. Evict row 71 and clamp the selection to surviving IDs. Resume tail following only
on an explicit action or when the user reaches the bottom. Filter on a worker and ignore an obsolete generation.

**Second: a diff view.** Reuse [the diff parser](../../diff/diff.fm). It owns parsed lines, not the viewport.
Compute the edit script outside the build. Share row identities between unified and side-by-side modes.

```text
diff.review_view(id, state, revisions, document, layout, options, stage) → Review_Action
A: lines 8–9 deleted; B: line 8 added; next common line is A:10 / B:9
```

Use Tower review and Socle's configuration comparison. Switch modes on the common line. Keep both line numbers,
selection and scroll anchor. A phantom padding row has no source line. Reject a stage request after either
revision changes. Test an empty file, a missing final newline and a line wider than the viewport.
Compare pixels before and after Tab. A transparent viewport must keep its background and deletion colours.
Check the edge too: removing the entire focus indicator also preserves the interior.

**Third: a property grid.** [The grid](../../designer/property_grid.fm) owns the draft. The caller owns
the selection and history. Field names identify rows across translations and section moves. The
[example](../../../examples/property_grid/panels/panels.fm) covers mixed values and advanced settings.
A commit checks every original value before writing. One undo restores all originals.
Alternate undo and redo 10,000 times. The widths must return to 10 and 20 on every undo.
The mixed indicator must clear after each redo, even when both targets have changed since the first preview.

Designer binds the selected node's text and flags to a projection. Node addresses change when the document
moves. The Blueprint setters own strings and keep action labels in sync. Preview on a canvas copy so that
Escape and selection changes need no compensating history entry. Commit once through the Blueprint session.
Invalidate drafts on screen, node or document revision changes. Keep coupled ranges, appearance, layout,
item selection and the annotated Struct inspector with their specialized editors.

```text
property_grid(id, grid, selection) → Begin | Preview | Invalid | Commit | Cancel
objects A/B: width=10/20 → mixed → type 24 → preview both → Escape → 10/20
repeat and commit → one undo record restores both original values
```

Reorder translated sections during editing. Reject an invalid number without mutating either target.
Close one selected object before committing. The pending edit must not change the remaining object.

| Role | Integration cases | Boundary and hard case |
|---|---|---|
| Image view | Galerie pictures, Papier clipboard | Fit, pan, zoom, rotate and compare. Keep the same image point under the pointer after a quarter turn. |
| Timeline | Plume diagnostics, Wren request phases | Map time to pixels relative to the visible origin. Select a short event late in a long recording without losing precision. |
| Chart | Tower token statistics, Inspecteur CPU history | Decimate off-thread. Preserve extrema and missing samples. Keyboard inspection reads the original value. |
| Breadcrumb | Classeur folders, Designer node path | Emit a stable segment ID. Collapse middle segments without merging equal labels or hiding the current item. |
| Token field | Wren status items and metrics, Plume ruler columns | Paste several tokens during composition. Validate each token. Backspace first selects, then removes. |
| Split button | Cliché Save as, Galerie Export | Expose primary and menu actions separately. A disabled primary can still offer a valid alternative. |
| Wizard | Atelier navigation, Socle installation | Keep validated drafts on Back. Reject a late validation reply from the previous page. |
| Inspector | Wren network response, Classeur JSON document | Expand lazily. Detect cycles by identity. A collapsed subtree must not fetch its children. |
| Contextual command bar | Classeur selection, Tower session list | Resolve selection again on dispatch. Move low-priority commands into overflow without losing shortcuts or reasons. |

### 23. Create a working application

**Linux entry point:** `./build/trame new notes`. See the [generator](../../../tools/trame/new_linux.fm)
and the [offline test](../../../tools/trame/new_linux_test.fm).
The command takes a project name, toolkit source and local template inputs. Validate the name and destination
before writing. Stage a complete tree beside the destination. A failure leaves an existing directory untouched.

```text
notes/
  src/                    window, theme, persistent settings, translation, commands, update integration
  src/md/README.md        ownership and file index
  tools/notestool/        build, test, checks, release and site
  tests/                  headless session and a command regression
  lexicon.lex, pins.lex   one declared toolkit source
  flake.nix, flake.lock   same toolkit and compiler revisions
  .github/workflows/      checks, release, site
  AGENTS.md, README.md, ROADMAP.md, CHANGELOG.md, changelog.d/README.md
```

**First vertical slice:** open a themed window, invoke `document.new` from the menu and palette, type a title,
change language, close, reopen and recover the preference. A test drives this without a display. The update
command uses a fixture provider in tests. No sample project needs a live publishing account to build.
The Formula tool owns automation. Shell shortcuts only create the build folder and invoke it.

**Acceptance:** seed the compiler, toolkit, native inputs and template cache. Disable network access. Generate
in a path containing spaces, build debug, run headless tests and validate Nix, release metadata and the site.
Delete one required input. The error names the missing pin before generation starts. Run again over a file
the user edited. The generator must not overwrite it. Check the generated project against the next candidate.

### 24. Remove obsolete paths and automate repeated migrations

**Migration commands.** Run these from the toolkit root in the development shell.

```sh
./build/trame migrate commands ../tower
./build/trame migrate commands ../classeur --check
./build/trame migrate commands ../tower --apply
./build/trame migrate views ../wren --check
```

Default to a preview. `--check` reports outstanding changes. `--apply` creates a patch in an isolated checkout
and tests it against the captured application revision. It does not publish an application. Reject a changed
source revision before applying a result. The second run must produce zero edits.

For [dependency pins](pins.md), run `./build/trame migrate pins ../tower v0.401.0`.
This command checks the Nix lock twice and stages the three changes together with `--apply`.
It does not run the application tests. Run them before committing the staged patch.

For views, select the validation command from tracked entry points. A checkout name has no meaning in a clone.
Wren separates its dependency builder from its test runner. Its native build and pin checks need the recorded
submodules, while Formula must check the candidate toolkit through `WREN_TOOLKIT`. Keep both submodules and
all build products inside the clone. Require a real engine image before testing: Wren's Linux runner accepts
an empty image and then omits tests that execute JavaScript.

```text
Before: toolbar click → queue Statistics
        key press     → queue Statistics
        palette index → queue Statistics
After:  toolbar_command(actions, "session.stats", presentation)
        command_key(actions, "session.stats")
        command_choice(actions, palette, choice)
        run callback  → queue Statistics once after the frame
```

1. Resolve imports and symbols with Formula. Find command declarations, bindings, handlers and consumers.
2. Join uses by a declared stable ID and a proven target. Never derive an ID from a label or an enum spelling.
3. Preserve state, dynamic labels, translated text, scope, numbered tabs, queue ownership and form values.
4. Rewrite only unambiguous spans. Keep comments and formatting. Report every ambiguous site with file, line and reason.
5. Compile and run tests in isolation. Show the patch, untouched sites, input revisions and failing command.
6. Re-run the transformation. Reject a nonempty second diff. Remove the old helper only after its last use is gone.

**Hard fixtures:** a local `menu_command` shadows a toolkit name; the toolkit import has an alias; one handler
frees the current view; two commands share a label; a menu changes counters while open; a stale choice loses
its session. Tower must still queue. Classeur must still dispatch directly. Remove the extra `typed_take(' ')`
only when the target toolkit consumes the winning Space shortcut. Verify that two typed spaces leave one.

**Cleanup beyond commands:** compare near-identical functions across applications, unused options, stale naming,
old build paths and documentation for removed behavior. Record the replacement and its two real callers.
Change intent, implementation, fixtures, published examples and consumers together. Do not add a compatibility
alias to avoid updating a failing test. If symbol resolution cannot prove a mechanical edit, leave that site
for a human and report it. A clean suite checkout and item 22 are the final acceptance test.

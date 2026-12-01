# The close of a window

A press on the close button of a window stops its process. Before the stop, the process gets a bounded time to keep its unkept changes: a stroke of `paint`, the group of changes of `edit` and the change of `notes` that waits for its pause reach the store, then the process stops.

## Purpose

Each process of the desktop keeps its changes with no save action ([`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "9. A storage engine with one private store per process"), and most of them keep a change after a pause: `paint` after one second with no change ([paint_application.md](paint_application.md), "The keep is coalesced"), `notes` after one second with no key ([notes.md](notes.md)), `edit` at the end of a group ([editor.md](editor.md)). A close in that time lost the change, because the close stopped the process at once. A principal who draws a stroke and closes the window expects the stroke at the next start.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "9. A storage engine with one private store per process": the change that the principal sees before a close is the change that the store holds after it.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "2. Sandbox by default": a process gets no new grant, and it cannot keep its window open against the principal.
- A close stays a close: a process that does not answer is stopped. The principal never waits on a process past a bound.
- The stop stays the stop that the compositor asks of the root service with `display.Control.Stop`, so the root service and the supervision of a start list read one cause for each close: a stop that a principal asked.
- `Control.Stop` names the client by its handle in the compositor and by the generation that the root service gave in the tag of its `Client_Add`. The compositor gives the handle number of a removed client to the next one, and a stop of the bound can leave before the compositor reads `Client_Remove`: the generation keeps that stop from the next client.
- A process with no unkept change stops at once, as before.
- A process that says nothing keeps the close of before: the display library answers for it.

## The chosen form

### The exchange

1. The principal presses the close button of a window, the item "close" of the menu of a window plate, or the act "close" of the palette. The compositor records the time of the press for the client, moves the window out of the front, so the keys go to the next window and a pointer lock of the window ends, and sends the event `Close_Asked` to the window. From then on it sends no key and no pointer event to the window.
2. `display.next_event` reads `Close_Asked` and gives it to the process. If the process never called `display.unkept_changes_set`, it keeps no change, and the library answers `Close_Ready` at once.
3. A process that keeps changes keeps its unkept change now, with no pause: it asks for its keep at once, and waits for the result of the store.
4. The process calls `display.unkept_changes_set(window, unkept)` in each turn of its loop, after it took its events and asked for its keep. The first call with false after `Close_Asked` answers `Close_Ready`.
5. At `Close_Ready`, the compositor sends `display.Control.Stop` for the window to the root service, which stops the process as before.
6. If no `Close_Ready` comes within `display.CLOSE_ANSWER_BOUND_MILLISECONDS` of the press, the compositor sends `display.Control.Stop` and writes one line: the window did not answer the close.

### The state of a window in the library

The display library keeps four facts in `display.Window`. Only the thread of the window reads and writes them.

- `keeps_changes`: the process called `display.unkept_changes_set` at least once. From then on, only that call answers the close.
- `unkept_changes`: the process holds a change that its store does not hold yet, as its last call of `display.unkept_changes_set` said.
- `close_asked`: `Close_Asked` came.
- `close_answered`: `Close_Ready` is in the command ring of the window.

The library answers once: at `Close_Asked` for a process that keeps no change, or at the first `unkept_changes_set(window, false)` after `Close_Asked` for one that keeps changes. A full command ring keeps the answer due: the next `next_event` sends it for a process that keeps no change, the next `unkept_changes_set` for one that keeps changes. While an answer is due and not sent, `display.wait_events` adds the room of the command ring to the wait, so the wait ends when the compositor reads the ring and the next turn sends the answer. Past the bound, the compositor stops the process anyway.

**Why the answer of a process that keeps changes waits for its call.** `next_event` gives the events in order: the release of a stroke, then `Close_Asked`, can come in one turn. The process marks the stroke as unkept when it takes the release, after `next_event` gave it. An answer inside `next_event` would read the state before the stroke and stop the process with the stroke unkept. The call at the end of the turn reads the state after each event of the turn.

### The state of a client in the compositor

The compositor keeps four facts for each client in `bar.Window_Close`, and the pure procedures of `bar` (`window_close.odin` there, with host tests) decide each change of them:

- `asked_at`: the time of the system, in milliseconds, of the press, or 0.
- `stop_due`: the answer or the bound came, so the stop is due.
- `stop_sent`: the control ring took `Control.Stop` for the client.
- `answers_refused`: the `Close_Ready` records that the compositor refused.

The compositor sends `Control.Stop` once for each client: at the first `Close_Ready` after the press, or at the bound. A second press on the close button while the close runs does nothing more. `Client_Remove`, at the reap of the process, frees the slot and its facts. A `Close_Ready` with no press before it, or with a value that is not 0, is refused and counted: it never stops a process, and `client_remove` writes the count in one line.

**The turn.** The compositor takes the bound of each close in each turn of its loop, after the records of the windows, so an answer that came in the turn goes before its bound. The loop wakes at the nearest bound. A stop that a full control ring refused waits for the room of that ring, not for a time: the loop sleeps until the root service reads the ring.

**`Close_Asked` is never dropped.** A full ring of the window keeps it in a flag of the client (`close_event_due`), as the answer of a surface request is kept; `window_events_pass` sends it before the queued events, and the loop waits for the room of that ring. The queue of the events, which can refuse a record when it is full too, never holds it.

### The bound

`display.CLOSE_ANSWER_BOUND_MILLISECONDS` is 5000. Its kind is a plan value. Its reason: the keep of each process of the system at a close is one commit of a band of rows or of one text, a few milliseconds on the machine of the test, and 5 seconds is the longest wait of a change for its keep in `paint` and `notes` already. A principal who presses close sees the window go within that time.

A process whose keep takes longer is stopped in the middle of its keep. Each commit of the store holds a whole object ([paint_application.md](paint_application.md), "Each committed state is one whole picture"), so the store keeps the state of the last commit, never a part of a change.

### The three applications

- **`paint`.** At `Close_Asked`, paint writes which path the close takes: a keep first, or no change that waits, so a reader and the machine test see it. The keep of the open picture is due at once: `paint_model.keep_step` takes the close as the end of the pause, and `keep_wake` wakes the loop at once. The unkept change is the band of changed rows of a named picture, a keep that runs, or a long change that runs on the worker of the changes, whose rows go to the band at its end. A keep that the store refused has no unkept change during its wait for the next try: the status line said that the picture is not kept, and the close does not wait for a second refusal.
- **`notes`.** At `Close_Asked`, the change that waits for its pause is due at once. The unkept change is a change that waits, or a write that the store thread has not answered yet.
- **`edit`.** At `Close_Asked`, `edit` commits the group of changes in progress. Its write runs on the thread of the window, so the answer goes after the commit in the same turn.

## The refused forms

- **The process stops itself at `Close_Asked`.** A stop of itself with `Stopped_On_Request` is another cause for the root service: the supervision of a start list starts such a row again, and the root service does not see a stop that a principal asked. One stop path, through the root ring, keeps one cause for each close.
- **A close with no bound.** A process with a fault in its keep, or a loop that reads no event, would keep its window open against the principal.
- **The keep of each change at once, with no pause.** A stroke is a change at each event of the pointer: one version for each point, which the pause exists to avoid ([paint_application.md](paint_application.md), "Refused forms").
- **A flag at the open of the window that it takes the close, with no state.** A window that takes the close does not always hold an unkept change. The question is what waits at the press, which only the process knows then: the first call of `unkept_changes_set` says that the process keeps changes, and each call says what waits.
- **Keys and pointer events after the press.** A key after the press makes a new change, which delays the answer and which the principal does not expect to keep.
- **The timer in the root service.** The root service would hold a time for each window; the compositor already holds the press and the window.

## Subtle points

- **A change after `Close_Ready` is lost.** The compositor sends no input after the press, but a call of the console to `paint` (`paint.line`) between the answer and the stop changes the picture, and the stop drops it.
- **The answer is due, not lost, on a full ring.** A process whose full command ring refused the answer wakes when the compositor reads the ring, and sends it in that turn. The bound covers a process that never turns again.
- **The order of the events.** The compositor reads the input in order, so the release of the last stroke before the press reaches the window before `Close_Asked`.
- **Each window reads its events with `display.next_event`**, the interface package included (`interface.window_events`, `interface.window_next_event`), so each window gets the answer of the library. A window whose loop is stuck gets the stop at the bound.
- **The close of a console.** The window of a console is the window of a terminal, and the root service decides what its stop ends. This exchange comes before that stop and changes nothing in it.

## State

Built: the event `Close_Asked`, the command `Close_Ready`, the state of the window in the display library with `display.unkept_changes_set`, the state of the client and the bound in the compositor, the keep at the close in `paint`, `notes` and `edit`, and the machine test of a stroke that a close at once keeps, and of a window that never answers and stops at the bound (the test module `close_unanswered`).

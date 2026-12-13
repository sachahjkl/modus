# The close of a window

A close asks the process to keep its changes before it stops. If the store refuses a write, the principal decides how to proceed.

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
6. If no answer comes within `display.CLOSE_ANSWER_BOUND_MILLISECONDS` of the press, the compositor sends `display.Control.Stop` and writes one line: the window did not answer the close.

### The state of a window in the library

Only the window thread reads and writes the close state in `display.Window`.

- `keeps_changes`: the process called `display.unkept_changes_set` at least once. From then on, the process answers after it handles its events.
- `unkept_changes`: the process holds a change that its store does not hold yet, as its last call of `display.unkept_changes_set` said.
- `close_asked`: `Close_Asked` came.
- `close_answered`: `Close_Ready` is in the command ring of the window.
- `close_tag`: the tag of the request. Both answers echo it so an earlier answer cannot end a retry.
- `close_refusal_due`: the store refused a write and the command ring has not taken the refusal.

A full command ring keeps the answer due. `display.wait_events` waits for room. The next `next_event` or `unkept_changes_set` retries a pending refusal before any ready answer.

**Why the answer of a process that keeps changes waits for its call.** `next_event` gives the events in order: the release of a stroke, then `Close_Asked`, can come in one turn. The process marks the stroke as unkept when it takes the release, after `next_event` gave it. An answer inside `next_event` would read the state before the stroke and stop the process with the stroke unkept. The call at the end of the turn reads the state after each event of the turn.

### The state of a client in the compositor

The compositor keeps one `bar.Window_Close` per client. The pure procedures in `bar/window_close.fm` decide each transition:

- `asked_at`: the time of the system, in milliseconds, of the press, or 0.
- `stop_due`: the window is ready, the deadline passed or the principal chose to discard changes.
- `stop_sent`: the control ring took `Control.Stop` for the client.
- `answers_refused`: the count of malformed or unexpected answers.
- `tag`: the serial of the last close request, retained across Return and Retry.
- `choosing`: the principal has a choice pending for this client.

The compositor sends `Control.Stop` once at `Close_Ready`, at the unanswered bound or on explicit discard. A second press while the close runs does nothing. `Client_Remove` frees the slot and its facts.

**The turn.** The compositor takes the bound of each close in each turn of its loop, after the records of the windows, so an answer that came in the turn goes before its bound. The loop wakes at the nearest bound. A stop that a full control ring refused waits for the room of that ring, not for a time: the loop sleeps until the root service reads the ring.

**`Close_Asked` is never dropped.** A full ring of the window keeps it in a flag of the client (`close_event_due`), as the answer of a surface request is kept; `window_events_pass` sends it after the queued events so that the last key reaches the window before it saves, and the loop waits for the room of that ring. The queue of the events, which can refuse a record when it is full too, never holds it.

### The bound

`display.CLOSE_ANSWER_BOUND_MILLISECONDS` is 5000. Its kind is a plan value. Its reason: the keep of each process of the system at a close is one commit of a band of rows or of one text, a few milliseconds on the machine of the test, and 5 seconds is the longest wait of a change for its keep in `paint` and `notes` already. A principal who presses close gets an answer or a stop within that time.

A process whose keep takes longer is stopped in the middle of its keep. Each commit of the store holds a whole object ([paint_application.md](paint_application.md), "Each committed state is one whole picture"), so the store keeps the state of the last commit, never a part of a change.

### The three applications

- **`paint`.** At `Close_Asked`, paint writes which path the close takes: a keep first, or no change that waits, so a reader and the machine test see it. The keep of the open picture is due at once: `paint_model.keep_step` takes the close as the end of the pause, and `keep_wake` wakes the loop at once. The unkept change is the band of changed rows of a named picture, a keep that runs, or a long change that runs on the worker of the changes, whose rows go to the band at its end. A keep that the store refused has no unkept change during its wait for the next try: the status line said that the picture is not kept, and the close does not wait for a second refusal.
- **`notes`.** At `Close_Asked`, the change that waits for its pause is due at once. The unkept change is a change that waits, or a write that the store thread has not answered yet.
- **`edit`.** At `Close_Asked`, `edit` commits the group of changes in progress. Its write runs on the thread of the window, so the answer goes after the commit in the same turn.

## A refused write at close

A refusal is an answer. Silence is not. A window that still holds
changes can answer a pending close once with `Close_Not_Kept`. Like
`Close_Ready`, it has no payload. The library retains a pending answer
across a full ring. After sending a refusal it clears the close request
and keeps the changes. Only the compositor can resume input.

On a screen of memory, apply Return immediately. Only a remote viewer
can operate this screen, and the viewer cannot see or answer a trusted
dialog ([remote_display.md](remote_display.md)). Waiting for a choice
would block the desktop. Discarding the changes would lose the text.

The compositor suspends the stop deadline for that answered request.
It owns the choice and its words. The client cannot draw over the
choice or receive its input. Retry starts a fresh bounded close.
Return restores focus and editing with the original text. Close without
saving uses the same generation-checked stop as a ready answer.
Silence still ends at the original deadline. A stale refusal, a second
answer or a refusal with data cannot postpone a stop. Removal clears
the choice before the slot can be reused. Concurrent refusals must
each retain their choice.

Only an explicit user choice can abandon unsaved changes after the
refusal. Giving an application an unconditional veto conflicts with
the sandbox. Treating a refusal as silence loses text after the bound.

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

The close test gives Notes room for the store root only. A real write
refusal keeps the draft alive. Wait for the first drawing of each choice
before sending keys: a refusal alone does not mean that input is armed.
Retry must produce a second refusal. Return must keep the draft and
restore focus. Discard must stop the process. A silent window follows
the separate unanswered path.

Built: the event `Close_Asked`, the commands `Close_Ready` and `Close_Not_Kept`, the trusted close dialog, the state of the window in the display library with `display.unkept_changes_set`, the state of the client and the bound in the compositor, the keep at the close in `paint`, `notes` and `edit`, and the machine test of a stroke that a close at once keeps, and of a window that never answers and stops at the bound (the test module `close_unanswered`).

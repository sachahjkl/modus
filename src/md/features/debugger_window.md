# The window of the debugger

## Purpose

A developer chooses a process in a list, follows it with a key or a click for each act, and reads its threads, its stack, its variables, its source line and its memory in one window. Before, the console was the only way: one typed line for each table. With the list of the processes, the debug place field and the clicks on the rows, a developer needs the console for no act of the debugger.

The guide is [`docs/TOOLS.md`](../../../docs/TOOLS.md), "The window of the debugger".

## Constraints

- **The debug access is one right, in one place.** The service `debugger` holds the handle with the right to debug a process, and the root service decides which process a caller can debug. A second holder of that right is a second place to check.
- **A command is a function.** The exports of the service are typed functions with described records. A window that reads a text of the console would break that rule.
- **The service debugs one process at a time**, for one caller.
- **The window never waits for the service.** A call of the service enters another process and waits for its answer. The service can be slow, stopped or gone: the window still draws, takes keys and says what happened ([background_work.md](background_work.md)).
- **No cut text.** A procedure name has up to 80 bytes, and the text of a breakpoint up to 160: a row of the window is as high as its text needs.

## The chosen form

**A client of the service, as the console is.** The process `debugger_window` has a connection of its own to the service `debugger`, and calls the same exports: `processes`, `attach`, `threads`, `stack`, `locals`, `source`, `hold`, `release`, `step`, `step_line`, `step_over`, `events`, `break_at`, `watch`, `breaks`, `break_remove`, `registers`, `memory`, `detach`. It holds no right over a process. Its grants are the connection to that one service, the boot image for the description of the exports, and the grant to act for the principal.

**No call on the thread of the window.** Each call of the service, the connection to it, the map of the boot image and the check of the records run in a job of `interface.Background_Work`. The thread of the window draws, takes the input and copies data in memory only. The window keeps two views: the shown view, which each frame draws, and the work view, which a job fills. Before an ask, the window copies the shown view into the work view and writes the request; after the take, it copies the work view back. So a copy runs once for each act and each read again, never in a frame, and no memory is shared while a job runs.

**The acts wait in a queue.** A key or a click while a job runs goes into a queue of 8 acts, which the window empties one job at a time, in order. 8 is a plan value: a developer presses a few keys during one call. Past it, the act does not run, and the status line says so: no act is lost in silence. The read again by the period is no act: it is asked only when the queue is empty and no job runs.

**Each call has a bound.** Each call gives `system.call_isolated` the deadline `system.answer_deadline`: the answer bound of the services (`ANSWER_BOUND_MILLISECONDS`, a plan value of the system: a service answers in milliseconds, so a service that is silent for that long hangs). The service itself waits for the root service with a bound of its own. While a job runs for longer than one period of the read again, the status line says which act waits for the service.

**A refusal is a sentence.** A call that the service refuses, or that the path ends, gives the sentence of its error record, which `sentence.export_error_text` writes from the description of the export: "debugger.attach: the caller has no grant for this: ...". The status line shows it, and one log fact gives it, once for each new sentence. The window shows no code and no name of an outcome.

**A lost connection is opened again.** After an outcome that leaves the connection in doubt (`system.connection_to_renew`: the service stopped, the deadline passed, the answer was unreadable), the job ends the connection and says so; the debugging ended with it, so the window shows no process attached. The next job asks the root service for a new connection. The service starts on demand, so a window whose service stopped reaches a new one at the next read again.

**The list of the processes.** With no process attached, the left pane shows the processes that this window can debug, in place of a name to type. The export `processes` of the service gives their names. The service does not decide the list: it asks the root service with the command `Debuggable` of the root ring, on behalf of the caller, as `attach` asks with `Debug`. The root service applies the same rule (`debug_refusing_grant`, the principal, the grant to act for the principal) and gives one name for each command, with the place of the next one in its table. The service waits 30 s at most for the whole list, a plan value strictly under the 60 s bound of the call of the window, so the window reads the sentence of the service and not the end of its own wait; it refuses a place that does not move forward, and keeps a name once. So the list and the attach never disagree: a process is in the list when the root service gives its debug access to this caller. A process with a name that another process of the list has is shown once: the attach names a process by its name. The window reads the list again by the period, so a process that starts or stops shows. A click on a row, or Enter on the chosen row, attaches; up and down choose a row.

**The rows come back as records.** A call of a service gave its caller only the number that the export returns. The call of the system library now also copies the records of a Table result into the memory of the caller, at most those that the memory holds. The console had this code for itself; the window uses the shared form.

**The layout of a record is checked at the start.** The window declares the records of the rows that it reads. The description of each export in the file of the service states the size of its record. The window compares the two at its start, and attaches to nothing when one differs.

**The window reads again by a period.** A thread that ran can stop at a breakpoint with no key of the window. With a process attached, the window takes the events of the service and reads the threads again each 500 ms, and the memory view with them; with none, it reads the list of the processes.

**The input goes through the elements of the interface.** The window gives the events of its surface to the input of the frame (`interface.window_events`). The debug place is an `interface.text_input` field; the three acts on the debug place are `interface.button` elements; each row that takes a click is an element of the frame (`interface.element_interact`), so a press and a release on one row activate it, and the row joins the order of Tab. A key that no element took is a key of the window. Escape takes the focus from the field, so the letter keys act again. The window acts after the frame, then draws the frame again: an act changes the rows that the frame drew.

**The debug place.** A debug place is a text that names a place of the debugged process, in the form that the export takes: the full name of a procedure (`debug_target::add_step`) or a file and a line (`src/modules/tests/debug_target/main.odin:82`) for `break_at`; an address (`0x403010`) or the value path of a global (`debug_target::rounds`) for `watch` and `memory`. The window passes the text as it is: the service parses it, and its error says what is wrong. The window computes no address.

- **break at** calls `break_at` with the text.
- **watch** calls `watch` with the text and 8 bytes. A last word `1`, `2`, `4` or `8`, after a space, is the length instead: `debug_target::shape.phase 4`. A value path and an address hold no space, so the word is never a part of the place.
- **memory** calls `memory` with the text and 128 bytes: the eight rows of 16 bytes that the card of the memory shows.
- A break or a watch that the service took empties the field: its text is now in the card of the breakpoints. A memory view keeps the text, so the developer reads near it with one edit.

**The memory view.** A card of its own, between the source and the stack, the full width of the right column: each row is its address with no leading zero, 16 bytes in hexadecimal and their printable characters, in the font of the cells. An address of the process is below `USER_END`, so it has 12 hexadecimal digits at most, and a row of 12 + 47 + 16 characters with two gaps of 8 pixels is exactly the width of the card: the process checks that width at its build. The window reads the view again with the threads: a byte that the process writes shows at the next read.

**A click on a row does what a key does.** Each click is an act that a key already has, so a developer learns one set of acts:

- a row of the threads chooses that thread, as up and down do;
- a row of the stack chooses that frame, as page up and page down do;
- a row of the source puts a breakpoint at its line, as `b` does for the line of the chosen frame;
- a row of the breakpoints removes that breakpoint, as the key of its number does.

**The breakpoints have a card of their own**, under the card of the process. Its first row is at a fixed place, so the machine test clicks it with no read of the log.

## The refused forms

- **The calls on the thread of the window with a short deadline.** A deadline bounds the wait; it does not remove it ([background_work.md](background_work.md), "Refused forms").
- **An act refused while a job runs.** The machine test, and a developer, press the next key as soon as the log or the window shows the last act: the act would be lost for a job that ends a few milliseconds later.
- **A list read by the window with the grant Inspect.** The window would hold a right over the machine, and would list processes that the root service refuses: the list and the attach would disagree.
- **A list that the debugger service computes.** The rule of the debug access reads the start grant set of each process, which only the root service holds. A second copy of the rule is a second place to check.
- **The whole list in one completion of the root ring.** A completion holds 56 bytes: two names at most. One name for each command, with the place of the next, needs no memory shared with the root service, and the list is short: the processes with no grant of their own.
- **A typed name beside the list.** A name that the list does not hold is a name that the root service refuses: the field would only give a refusal.

- **A window inside the service.** The service would draw, take keys and hold the debug access in one process. A fault of the drawing would then be a fault of the process that can stop any thread.
- **A window that holds the right to debug.** Two processes with the right, two checks of who can debug what.
- **A read of the records by their description**, field by field and by name, as the tool does for a call from the host. It needs no declared record, and it costs a search of a name for each field of each row at each read. The check of the sizes at the start finds the same fault for less.
- **A package of the records that the service and the window both import.** The step that describes the exports of a module reads the records in the source of that module.
- **`interface.list_with_choice` for the stack and the threads.** It takes the pointer and the keys, but it draws each row on one line of 24 pixels and cuts a longer name. The window keeps its rows of the lines that their text needs, and takes the pointer on each one with the same element input.
- **A test of the pointer place by hand.** A second rule of what a click is, beside the one of the interface: the focus, Tab and the release on the same element would differ from every other window.
- **A parse of the place in the window**, to name the error before the call. The service parses it already; a second parser would be a second form of the place that can differ.
- **A choice of the length of a watch by four buttons.** Four elements for one number that the developer types in the same line in the console.
- **A typed count of bytes for the memory.** The card shows eight rows; a larger count gives rows that it does not show, and a smaller one is a part of the same rows.
- **The memory in the card of the variables**, as a third view. That card is 312 pixels wide inside: a row of 16 bytes needs 616.
- **A click on a breakpoint that puts its text in the field.** A useful act, but no key does it; a click that removes keeps one set of acts.

## Subtle points

- **A size is not a layout.** Two fields that change places keep the size of their record. The check finds a record that grew or shrank, which is the change that the service makes when a text gets longer.
- **A frame with no line.** A thread that waits in the kernel is at an instruction of the system library in assembly, which has no source line: its caller is the next frame.
- **The source text.** The service gives the path, the line and the hash of the file at the build. The text of the line is not on the machine: the window says so, as the service does.
- **Who is attached.** While the console is attached to a process, the window attaches to nothing: the export fails, and the status line gives its sentence.
- **The field holds the keys.** While the debug place field has the focus, `h`, `s` and each other letter are characters of the place. A press on a button or a row takes the focus from the field.
- **A key follows the last shown view.** The window maps a key to an act when the key comes, by the view that it shows then: with no process shown, up and down move the chosen row of the list, and with one, they are acts of the threads. A key that comes while the job of an attach runs is a key of the list, not of the threads. Only the window moves the chosen row of the list, so that key needs no job.
- **An act works on the newest view.** An act in the queue reads the view of the moment it runs, not of the moment of its key: down after down chooses two threads down, whatever the job between them read. A click names the row of the frame where it was drawn; a job between the click and its run can move that row.
- **The ask copies the view.** A job of the read again starts from the view that the window shows, so the status line of the last act stays until the next act changes it.
- **The row of a removed breakpoint.** The click removes the breakpoint, and the row leaves the next frame with the focus that the press gave it: no element has the focus then, and the keys act on the window.
- **A memory view of a page that ends.** The kernel reads only the pages that the process maps: the view has fewer rows, and the card says how many it shows.

## State

Built: the window, the shared call that gives the records of a Table result, a breakpoint at the line of the chosen frame and its removal, the registers of the chosen thread, the debug place field with a breakpoint, a watch and a memory view at a typed place, a click on a row of the threads, of the stack, of the source and of the breakpoints, each call in a job of the background work with the answer bound, the sentence of each refusal, the connection opened again after a loss, the list of the processes from the command `Debuggable` of the root ring, the test in the machine of the debugger with a stop of the service. Left: nothing.

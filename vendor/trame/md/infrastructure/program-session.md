# A program driven by its tool: the session, the port, the waits

A program's tool (`live`, `shots`, `bench`) starts the program on a desktop nobody sees, drives its window over the
DevTools protocol, then ends it. Four programs wrote this part each: two whole sessions (papier, inspecteur) and two
more connect loops (atelier, opencode native). Their copies drifted: fixed ports in three of them, fixed sleeps in
three. The toolkit now has one session (`toolbox.Program_Session`), one free port (`toolbox.free_port`), one bounded
connection (`cdp.connect_wait`) and the waits that let a tool drop its sleeps.

## The irreducible parts

- A desktop of its own: `toolbox.Sway` (homes, cache, config, renderer). The session only composes it.
- The program in it, with `TRAME_DEVTOOLS=<port>`, its own environment and its log.
- Files the program reads at its start, written after the desktop's folder is made anew (`sway_start` empties it) and
  before the program starts: preferences, a desktop entry.
- A first connection with a bound, which fails at once when the program ended.
- An end: the program asked to quit, waited for with a bound, its exit code; then the desktop stopped with all it
  started.
- A restart in the same desktop and folders (what the program kept is read again).

## Decisions

- **The port is free, never fixed.** `free_port` asks the system for a listener on port 0 and lets it go. With a fixed
  port, a second run (another checkout's `live`, a `shots` beside it) cannot listen, and its tool drives the first run's
  window as its own: inspecteur's `shots` and atelier's `live` shared 9373. A port given back can be taken again before
  the program listens: `program_session_connect` then reads the program's log for the devtools server's "cannot
  listen" and says so, instead of driving another window.
- **The session does not connect at its start.** papier starts hidden and serves its window only after `show`; a tool
  connects when its window exists (`program_session_connect`), as many times as it needs (a window hidden and shown).
- **Files are data, not a callback.** `Program_File{path, text}` under the session's folder: what papier and inspecteur
  wrote before their start is a fixed text, and data needs no state passed through a `rawptr`.
- **The quit is the program's own.** `quit` is a command run in the session (papier: `papier quit`); none closes the
  window over the protocol (`Browser.close`). A program that does not end within its bound is stopped with the desktop,
  and its exit code is -1.
- **`connect_wait` belongs to `trame:cdp`, the session to `trame:toolbox`.** opencode native starts its program without a
  desktop (Windows too): it needs the free port and the bounded connection, not sway. `connect_wait` takes the program's
  process, optional, so a program that ended at its start fails the wait at once and not at its bound.
- **The program draws on lavapipe unless the tool asks for the GPU** (`Program_Options.gpu`, `software_vulkan.fm`).
  The sway session renders with pixman, but its program chose its own Vulkan driver: on the owner's machine, the
  NVIDIA card, which a test must never take, and whose pictures differ from the CI's. `VK_DRIVER_FILES` names lavapipe's
  manifest alone, and the implicit layers are off: NVIDIA's (`VK_LAYER_NV_optimus`) loads its driver into every Vulkan
  program. With no lavapipe on the machine the start fails and says so. Refused: falling back to the machine's driver
  (a test would then take the GPU without a word); `forceFallbackAdapter` in the renderer (a program's choice, not its
  tool's, and the loader still loads every driver to enumerate the devices).
- **Linux only through sway.** The session's file has no system suffix: `sway_start` already says why it does not run
  elsewhere, and the session returns that.

## Application startup

When the first frame needs saved state, the program can call `tasks.run_startup` before `host_open`.
The caller joins one worker before it reads the results. Only writes to a queued store are asynchronous.
The worker opens the store at its final address because its saver keeps a pointer to it.
Deferring the initial read past the join would expose an empty store to the first frame.
The join lets the caller pass stack data. The worker's heap allocations can survive the join.
The worker's temporary allocations expire when it exits.

`host.program_start` installs the logger and crash handlers on the initial thread. The Linux alternate signal stack
and the Windows stack guarantee apply to the thread that installs them. After installation, one startup worker
creates the session marker and then finds the previous report. The order lets the worker find unclean reports
that it just created. The worker returns a heap path, which the initial thread copies into the owner's allocator.
`no_session` skips the worker. If the worker cannot complete, startup logs the failure and exits with status 1.

On Linux, installing the crash handler can load the unwinder during its first backtrace.
Windows can resolve a default state folder through the shell when `LOCALAPPDATA` is missing.
These operations remain part of initial setup. The logger's writer handles all log file access during startup.

The blocking contract rejects calls from nonblocking code. A caller already marked as an interface thread
cannot start this worker, even between frames. Tests that need blocking fixtures after a frame use
`testkit.run_worker`.

The test runner can retain its interface mark between tests. Resolve the artifact directory on a fixture worker.
For a standalone session, prime the system theme on the same worker before the first frame.
An attached application owns its theme setup. The joined worker returns a heap string, independent of its temporary allocator.
Use the same ownership rule for required fixture bytes. Report a read failure at the requesting test after the worker returns.
When a test waits for a new file, absence is not yet a failure. Return the read status and allocate in the caller's chosen storage.

## Waits

A tool waits for a condition, with a bound; it never sleeps a guess. The window answers the conditions it can see:

- `wait_for`, `wait_name`: a box there or gone. `wait_name` also takes a `text`: the box of that name whose text holds
  it (a column's cell that shows its value: "every row has its CPU %"). The server already matched both; the client
  could not ask for both.
- `wait_idle`: three builds in a row with no animation and no posted call. A fade, an opening dialog.
- `wait_still`: the window's picture unchanged for a time. For what the box tree does not show and the interface does
  not call "moving": a terminal's grid, a picture uploaded by a chore, an icon decoded on a worker. Two captures with
  the same PNG bytes are the same pixels (one encoder, one input), so nothing is decoded. Its `still` is part of the
  condition (Playwright's "network idle" has the same shape), not a delay: the wait ends as soon as the picture has
  held that long, and fails at its bound.

A wait's bound is time, but it fails only on a tree built after the bound: the window first makes the builds the wait
needs to answer (`wait_ripe`). A window stalls at its start (a device made again for its surface, a first frame under
lavapipe) longer than a wait's bound; the first look after the stall read the tree from before it and failed, while the
text was on the screen one frame later. A window that never builds again never answers, as it never answers anything.

What no wait can see stays the program's to say: a history of samples that must grow (inspecteur's graphs). A program
that shows such data in a picture makes it ready at once in its demo mode; the tool does not sleep for it.

## Refused

- A session per program: the copies drifted in their ports, waits and stops.
- A fixed port per tool, or a block of ports (`testkit.Ports`): a block fits servers a test addresses by text; a window's
  port is asked once and passed to the program.
- Counting a window's chores in flight in `wait_idle`: it would answer more conditions, but it changes what "idle" means
  for every caller of the devtools server; `wait_still` answers the same need from the outside.
- An empty event injected while a wait is pending, to force builds of a window at rest: the ticker's wake already makes
  the host loop build a frame (`host_frame` builds on every wake), so a window at rest was never the cause.

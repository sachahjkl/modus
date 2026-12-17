# A local terminal

A program runs a shell, or a command, on this machine, in a pseudo-terminal, and shows it in `trame:term`'s grid. plume
runs its recipes and a shell in it; Tower logs an agent in through it; any program that wants a terminal gets the same
one. Before, only Tower had a terminal, and its pseudo-terminals ran on the opencode server, far away.

The default copy action uses the same queue as a paste request. Linux uses the window pump; Windows uses the clipboard
worker. A paste requested after a copy reads the new selection.

## The parts

- **`trame:pty`: the pseudo-terminal and its child.** Linux opens a pseudo-terminal (`openpty`), and its child becomes a
  session leader with the terminal as its controlling one (`setsid`, `TIOCSCTTY`), in a process tree that ends with the
  program (src/md/features/process-trees.md). Windows makes a pseudo console (`CreatePseudoConsole`) and gives it to
  the child through its attribute list. One API: `start` (a command, its folder, its environment, a size), `read` and
  `write` on a worker, `resize`, `stop`, the exit code.
- **`trame:vt`: the emulation.** libghostty-vt, Ghostty's terminal emulation, as Tower already uses it: the bytes of the
  child go in, a grid of cells, a scrollback, modes and a selection come out, and its encoders turn keys and the mouse
  into bytes as Ghostty does. It moves from Tower into the toolkit: its binding, its pinned build (Ghostty by commit,
  Zig by version and SHA-256), and the `term.Source` that reads its cells. Tower then takes it from here. A
  `vt.Terminal` knows no child: what it sends back (keys, a paste, the mouse, its answers) and its title and new size
  go to the program's callbacks, which `ui`'s side gives to `trame:pty` ([docs/vt.md](../../../docs/vt.md)).
- **`trame:term`: the grid on the screen**, as it is (src/md/features/term-rows.md, term-resize.md).
- **`trame:terminal`: a `Terminal`** joins the three ([docs/terminal.md](../../../docs/terminal.md)): a reader thread per
  child posts what it read to the interface's thread, which feeds the emulation and asks a frame; the grid's keys go to
  the child; the size goes to the child once the grid rests (term-resize.md); the end of the child is posted with its
  code. A package of its own, not `ui`: `ui` stays free of `vt` and `pty`, and a program without a terminal links none.

## Decisions

- **One emulator, Ghostty's.** It is the one whose answers programs expect (Tower measured it), fast, and its C API is
  stable since its tag `vt-1.0.0`. Refused: an emulator of our own (years of edge cases); a second one per program.
- **Built once, in the toolkit's prebuilt native libraries.** libghostty-vt is built by Zig, pinned, into the archives
  the toolkit's release publishes and the Nix package the cache holds, beside `trame_native`: a program's CI downloads it
  and builds nothing (the rule since the toolkit's v0.375). Zig is needed only where the toolkit builds its natives.
- **The interface never waits.** Reading the child blocks: a thread per child. Writing can block when the child does
  not read. The interface publishes input batches without locking. The writer takes the batches in arrival order,
  even when a paste arrives during a build. Start and stop run on a chore.
- **The size goes at rest**, once (`trame:term`'s rule): a shell paints its whole screen for each size it takes.
- **The child ends with the program**: its process tree (Linux: its group; Windows: a job object), so a shell left open
  is never orphaned.

## `trame:pty`'s choices

- **The secondary end by `TIOCGPTPEER`**, not by its path (`ptsname`, then `open`): no other process can open the
  path between the unlock and the open. Linux 4.13; the toolkit already needs 5.3 (`pidfd_open`).
- **A read wakes on a pipe of its own.** `close` does not wake a thread that waits in `read`, and closing a descriptor
  that another thread reads races with its reuse. `stop` writes one byte on the wake pipe; `destroy` closes after
  the reader returned.
- **Windows closes the console when the child ends.** The console's host keeps the output's pipe open after the child
  ends, so a read would wait for ever; a wait on the child's process (`RegisterWaitForSingleObject`) closes the console
  then, and the read sees the pipe's end as on Linux.
- **Two locks, not one.** `wait` may wait without a limit on the reader's thread; `stop` must still kill. The kill and
  the wait touch different fields of the tree, each under its own lock.
- **The exit code is a shell's**: 128 + the signal when a signal ended the child, so a program shows one number.
- **`TERM` is the caller's.** The package passes the environment as it is given: the emulator, not the terminal, knows
  which `TERM` it answers to.
## `trame:terminal`'s choices

- **Two halves: the interface's `Terminal` and a shared `Core`.** The `Terminal` holds what only the interface's
  thread touches (the emulation, the grid, the state the program reads) and is freed at once by `destroy`. The `Core`
  holds what the threads share (the pseudo-terminal, the queues, the threads), on the heap, counted with atomics: the
  `Terminal`, the start's chore, each thread and each post in flight hold one reference. The last one frees it, on
  whichever thread lets it go. `Core.t` leads back to the `Terminal`; `destroy` clears it, and every posted answer
  looks at it first, so an answer that comes late touches nothing freed.
- **Posts through a counted link to the State (`ui.task_link`).** A reader lives as long as its child, longer than a
  `ui.task`: it posts through the State's task box, counted, which outlives `ui.destroy`. A post whose State is gone
  is lost, and its loss releases its reference. A raw `ui.post` with a pointer to the State would write into a State
  freed.
- **Three threads per child, and a chore for the start.** The reader waits in `read`; the writer waits in `write` while
  the child does not read; the keeper takes the size, `stop` and the end. The keeper is apart from the writer because a
  write that waits must still be ended: its `pty.stop` kills the child, the write fails, the reader sees the end. The
  start's chore makes the threads (a thread made on the interface's thread is a system call). At `destroy` the keeper
  stops the child, joins the reader and the writer, destroys the pseudo-terminal, releases its reference, and frees
  its own thread (self-cleaning): nothing waits for it.
- **A destroy before the start answered** marks the `Core` closing; the chore sees it after `pty.start` and destroys
  the pseudo-terminal itself, without starting threads.
- **One post at a time for the output, a bounded inbox.** The reader appends to the inbox and posts only when no post
  waits: a child that writes fast costs one post per frame, not one per read. Beyond `INBOX_MOST` (1 MiB) the reader
  waits for a frame to take it: `yes` fills no memory, and the interface's queue never fills with its posts.
- **The size from the emulation's `resized`**, which `trame:term` calls once the grid rests: the keeper tells the child the
  last size it finds, and a size asked before the child started is the one it starts with.
  The build publishes both dimensions together. A worker wakes the keeper, so the build never waits for its lock.
- **`TERM` and `COLORTERM` are the emulation's**: `xterm-256color` and `truecolor` replace this process's (which describe
  the terminal the program was started from); the program's `env` comes last and wins.
- **`live()` counts the `Core`s not yet freed**: the one global, a process's count (atomic). A test, or a program's
  end, waits on it with a bound. Refused: a `destroy` that waits for the threads (the interface would wait for a child
  that does not die at once).

## Refused

- **A terminal per program** (Tower's own, plume's own): the same edge cases solved twice, and drifting apart.
- **A pipe instead of a pseudo-terminal for the recipes**: a compiler and a shell then believe they write to a file:
  no colours, buffered output that comes late, no line editing, no `isatty`.

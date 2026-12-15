<p align="center"><picture><source media="(prefers-color-scheme: light)" srcset="resources/logo/modus_light_transparent.png"><img src="resources/logo/modus_transparent.png" width="220" alt="The mark of modus: a heron of square pixels that stands on one leg in water, a blue body, a pale neck, an orange beak and a violet crest and tail, above the name modus in square letters"></picture></p>

# modus

<p align="center">
<a href="https://github.com/sachahjkl/modus/actions/workflows/ci.yml"><img src="https://github.com/sachahjkl/modus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<a href="https://github.com/sachahjkl/modus/releases/latest"><img src="https://img.shields.io/github/v/release/sachahjkl/modus?color=1d57ba" alt="release"></a>
<a href="https://modus.systems/"><img src="https://img.shields.io/badge/try_live-modus.systems-56b6c2" alt="try live at modus.systems"></a>
<a href="https://cache.modus.systems/"><img src="https://img.shields.io/badge/cache-cache.modus.systems-3b82f6" alt="object cache"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-555" alt="MIT"></a>
</p>

An operating system that generalizes programmatic interfaces between programs, called modules, sandboxed by default.
Every compiled program is one self-describing module format: the same file runs as an in-process library, an isolated sandboxed call host, a background service, a console command, or a desktop window. Processes call each other's functions with typed values and explicit, revocable handles instead of parsing text streams or sharing a global filesystem, and every write commits atomically with earlier versions kept so no program has a Save button.

![The desktop: console, life, monitor and plasma. The title bar of the window in front goes from blue to a darker blue; the others are quiet](docs/screenshots/desktop.png)

Try the desktop live in your browser at **[modus.systems](https://modus.systems/)**, boot the latest signed release locally with `nix run github:sachahjkl/modus#try`, or build from source with `nix develop --accept-flake-config -c modustool run`.

The project has three names: **`modus`** is the operating system (the kernel, services, desktop, modules and tools), **`modulus`** is its kernel, and **`lex`** is its console language and runtime.

## The idea: one programmatic interface for every module

On Unix and Windows, libraries, CLI tools, daemons, GUI apps and remote services each use a different interface. Calling another program means formatting flags, parsing stdout, or writing ad-hoc IPC, while every process inherits ambient access to `PATH`, `/etc` and user files.

`modus` replaces that split with one mechanism:

- **One module format, every role.** Every module carries a typed binary schema of its exports (parameters, records, enums, ranges, error records, and `Call_Outcome`). The exact same compiled file runs as a direct library (`load("tally")`), a sandboxed call host (`isolate("tally")`), a long-lived service (`connect("settings")`), a console command, a desktop window, or a tool an AI agent discovers through `manual`.
- **Typed calls across every border.** Processes pass typed records, tables and lent handles — never text to parse. The console evaluates the same calls interactively, filters typed tables directly, and runs the same exports from another machine over QUIC (`modustool call <key> "monitor.processes()"`):

```
settings.set(appearance = .light)
where(grants("notes"), state = "held")
monitor.processes()
```

- **Zero ambient access.** A process starts with zero handles: no global filesystem, no `PATH`, no network, no screen. Every capability is a revocable handle with exact rights and a reserved memory, processor and log budget.
- **Atomic versioned storage, no Save button.** Each change in a private store commits atomically on disk with earlier versions kept and per-principal encryption. A power loss leaves the state before or after a commit, never half of one.
- **Small, counted kernel.** `modulus` exposes 36 ring-based operations (checked by CI). Drivers, storage, networking, QUIC/TLS 1.3, the compositor and the module loader all run as user-space processes.

## What makes it different

Each claim names the module that shows it, and its picture below.

| Claim | Shown by |
|---|---|
| **One module in four roles.** A module describes each export, so the console completes it, checks its arguments and calls it; the same file is a process, a service, a library and a sandboxed call host. | `tally` in its four roles (`docs/screenshots/roles.png`); the completion list of the console (`docs/screenshots/console_completion.png`) |
| **A process starts with nothing.** It holds only the handles that it was given, with their rights, and every gift can be taken back through each chain of copies. | `rights`: the kernel does the operations that the rights allow and refuses the others (`docs/screenshots/rights.png`). `origin`: twelve cases of copies, gifts and revocations (`docs/screenshots/origin.png`) |
| **No save action.** Each change is one commit that a loss of power never cuts in half, and the state before it stays as a version. | `persistence_check` after a restart and after a loss of power (`docs/screenshots/persistence_check.png`, `docs/screenshots/power_loss.png`); `notes` and its versions (`docs/screenshots/notes.png`, `docs/screenshots/notes_versions.png`); the versions of an object (`docs/screenshots/storage_versions.png`) |
| **A fault stops one process, never the system.** Drivers are processes too, and a module that faults in an isolated call stops alone. A process can repair its own faults from a record in memory. | An isolated call that faults or loops (`docs/screenshots/isolated.png`); the fault ring (`docs/screenshots/fault_ring.png`); the disk driver as a process (`docs/screenshots/disk.png`) |
| **A small, counted kernel.** 36 kernel operations that the tool counts (`docs/PROPERTIES.md`, "1. Small kernel with a small, counted interface"), asked through one ring for each thread, with no driver, file system or network code in the kernel. | `threads`, `locks` and `scheduler` (`docs/screenshots/threads.png`, `docs/screenshots/locks.png`, `docs/screenshots/scheduler.png`) |
| **A verified start.** The boot program checks a signed list of the hashes of the system before the kernel starts, and stops with the file and its two hashes when one differs. | The boot display, and a start that fails (`docs/screenshots/boot.png`, `docs/screenshots/boot_fails.png`) |
| **Errors that say why.** A refusal of the kernel, the loader, a module or a service carries a typed `Call_Outcome` and an error record with the argument, its value and what was found; a fault gives its stack trace with source lines. | `errors` (`docs/screenshots/errors.png`); `inspect` on a process that faulted (`docs/screenshots/inspect_stopped.png`) |

## Try it

- **In your browser:** open **[modus.systems](https://modus.systems/)** to boot the full desktop in WebAssembly with no install.
- **In a local VM:** the Nix flake supplies every tool. Run `nix develop -c modustool run` (or `modustool run --console` for a headless serial console). In the machine, type `help()` in the console, or open the start menu from the bar.
- **On real hardware:** verify the compressed image with `modustool verify` before writing the release disk image to a USB key ([`docs/INSTALL.md`](docs/INSTALL.md)). For a development image, use `modustool usb-kit create <directory>` after the USB rehearsal. For a first boot, run `modustool hardware` under Linux to identify the input devices and display connectors. See the [USB rehearsal](docs/INSTALL.md#usb-rehearsal).
- **Intel 7265:** [Test startup, discovery, station setup, open Wi-Fi, WPA2 traffic on PSK-only and mixed WPA2/WPA3 networks, DHCP, ARP and ICMP](docs/INSTALL.md#prepare-the-intel-7265-firmware) through the simulated PCI queues. The Acer diagnostic checks startup only.
- [Test the native SSH server](docs/NETWORK.md#the-ssh-server) with OpenSSH and separate keys for status and shutdown.
- [Build a Wi-Fi desktop](docs/INSTALL.md#build-a-wi-fi-desktop) with an encrypted machine profile or [enter a Wi-Fi passphrase locally](docs/INSTALL.md#use-wi-fi-without-a-data-disk) and choose a desktop layout for one boot.

[`CHANGELOG.md`](CHANGELOG.md) lists each release (`modustool release_number` prints the newest). [`ROADMAP.md`](ROADMAP.md) lists planned work, and [`docs/COURSE.md`](docs/COURSE.md) walks through the system step by step.

## Pictures

![The palette: the key super opens it, one list of the modules, of the windows, of the commands of the console and of the settings narrows at each typed key, Enter starts the chosen module, brings the chosen window to the front or runs the chosen command](docs/screenshots/palette.png)

![The interface package: each element live, the draw table of the last frame, the damage by difference](docs/screenshots/interface_elements.png)

![The completion list of the console: "mcnt" matches monitor.count by a fuzzy match, the matched letters lit, each name with what it is and its signature](docs/screenshots/console_completion.png)

![One module in each role: the file of tally runs as a process, as a service, as a library in the console and as a sandboxed process](docs/screenshots/roles.png)

<details>
<summary>All 63 screenshots from the machine test</summary>

![The start menu: the button of the bar opens it](docs/screenshots/menu.png)

![The text of the system is a vector font with subpixel bands (Paper Mono by default); the process settings changes it to Spleen 8x16 and back while every window runs](docs/screenshots/font_vector.png)

![Six candidate fonts beside Spleen 8x16, each drawn in fixed point through the face of the cells, and a word of each enlarged](docs/screenshots/font_candidates.png)

Tables as parameters: one description, three ways to call (a direct call, a call host, a service), the same answers, the hostile cases and the cost of each way.

![Tables as parameters: one description, three ways to call](docs/screenshots/tables.png)

![The menu of the windows: a press on a line brings the window to the front](docs/screenshots/windows.png)

| | |
|---|---|
| ![The console](docs/screenshots/console.png) | ![The commands of the console](docs/screenshots/tools.png) |

![An isolated call: a module that faults or loops stops alone](docs/screenshots/isolated.png)

![A record and a lent handle in an isolated call: the module has the rights of the description, for the time of the call](docs/screenshots/records.png)

![Revocation: the console takes back what it lent, and the root service ends the machine grant of a process that runs](docs/screenshots/revocation.png)

![A line runs in the second thread of the console: the console keeps the keys, and Escape stops the call](docs/screenshots/running.png)

| | |
|---|---|
| ![Six processes pass records through six rings](docs/screenshots/rings.png) | ![A stopped process takes no record: the records wait in the ring](docs/screenshots/rings_stopped.png) |

![One process, five threads: each square is drawn by its own thread](docs/screenshots/threads.png)

![One queue of tiles, one lock, four threads: each tile has the tint of the thread that computed it](docs/screenshots/workers.png)

![A process with a part of the rights of two handles: the kernel does four operations and refuses five](docs/screenshots/rights.png)

![The origin of a handle: twelve cases of copies, gifts and revocations, with the answer of the kernel](docs/screenshots/origin.png)

![A budget pays for each page and each thread; the kernel refuses when it cannot pay, and each page returns](docs/screenshots/budget.png)

![The limits of a budget: three threads that compute with no end use 5 %, 20 % and 60 % of one processor, and the kernel refuses 60 of 100 log records](docs/screenshots/limits.png)

![The boot display: the stages of the start on a line of time, the memory, the machine, the boot image, the processes](docs/screenshots/boot.png)

![A start that fails: the boot display stays, with the failure](docs/screenshots/boot_fails.png)

![The page tables as the kernel reads them: the direct map, the kernel stacks between guard pages, the kernel module, the half of a process](docs/screenshots/pages.png)

![Pages on first use and shared code: ten cases with the answer of the kernel, and the measures](docs/screenshots/frames.png)

![A service serves its own exports while it runs: the console draws in the window of paint with isolated calls](docs/screenshots/services.png)

![The log: records with a time, a process and a level, each value of a text in the color of its kind](docs/screenshots/log.png)

![One ring between two threads: the records of one second and the kernel entries that they cost, for two capacities and two ways to wait](docs/screenshots/flow.png)

![The manual shows the documentation that each module carries in its file](docs/screenshots/manual.png)

![The replacement of an import: agenda imports calendar, which has a fault; the loader gives calendar_fixed in its place after it compared the description of each export that agenda uses](docs/screenshots/imports.png)

![The console sets a replacement through the root service; process_modules() gives the modules of each process and the replacements that the loader applied](docs/screenshots/replacement.png)

![The information of the modules: the manual shows the table of all the modules, read from their flat tables, with who imports each one and the processes that run it; the console combines the same tables with where, sort and join](docs/screenshots/modules.png)

![One queue for several writers and several readers, with no lock: the records of one second and the kernel entries, against a queue with a lock](docs/screenshots/crowd.png)

![The time is a page that each process reads: the reads of one second from the page and with a kernel entry](docs/screenshots/time_page.png)

![A terminal with no escape sequence: flood writes millions of styled lines in one second, the terminal draws only the view](docs/screenshots/terminal.png)

![The view is held while the process continues to write](docs/screenshots/terminal_held.png)

![A key is a record from the terminal to its process: flood stops its lines at the key Space, and shows it in its edit line](docs/screenshots/terminal_keys.png)

![The process stopped: its terminal stays, with the lines that the process wrote](docs/screenshots/terminal_stopped.png)

![Four processors run the threads of one process at the same time; the same picture with 1, 2 and 4 threads](docs/screenshots/processors.png)

![The locks of the kernel: kernel entries and pages on first use of 1, 2 and 4 processes, two threads that wake each other, and the waits of each lock](docs/screenshots/locks.png)

![The scheduling strategies: round robin, fair and EEVDF side by side, with the wakes, the delay of a wake, the shares of spinners with weights, and the strategy that the machine uses now](docs/screenshots/scheduler.png)

![The block service: a virtio disk in a process, a ring, and the data in the memory of the client; blocks in one second and kernel entries for each request](docs/screenshots/disk.png)

![The storage service: the private store of the console, its limit of blocks, the stores that the principal sees, and a grant that the principal revokes](docs/screenshots/storage.png)

![The notes of a principal: the list of the notes by their first lines, the text wrapped at the width of the window, and no save action](docs/screenshots/notes.png)

![A persistent process after a restart of the machine: the test process persistence_check finds its note and its count of 1000 commits in its private store](docs/screenshots/persistence_check.png)

![A block of the note changed on the disk outside the storage service: the service serves the count, and persistence_check says that the note is damaged](docs/screenshots/persistence_check_damaged.png)

![The network: a virtio network device in a process, a network service with ARP, IPv4, ICMP echo and UDP, and an endpoint with a grant of one remote; ten cases with their answers, and the measures](docs/screenshots/network.png)

![A call from the host: modustool call reaches the process remote on one QUIC stream, which makes the isolated call and writes the typed result back; the counts, the public key, the connections that the root service made, and the last calls](docs/screenshots/remote.png)

![TCP in the process: server holds a listen grant on the port 80 and serves one table of connections from one thread; the peer of the test drops, reorders and repeats frames, resets a connection, opens 16 at once, and keeps 32 connections with no progress, which the server ends; the table shows the state, the bytes, the round trip and the congestion window of each connection](docs/screenshots/server.png)

![A simple HTTP/1.1 server: keep-alive, pipelining, HEAD and each refusal status, the pages of its private store that the console puts with server.put; the connections and the last requests, live](docs/screenshots/server_real.png)

![A developer tool: the address space of the console as a band scaled by pages, with each gap folded, the table of its mappings with the pages that have a frame, its modules, its threads with the state of the scheduler; a sample each 250 ms with its cost](docs/screenshots/inspect.png)

![The same tool on a process that stopped on a fault: each frame of the stack trace with its procedure and its source line, from the debug image](docs/screenshots/inspect_stopped.png)

![After a loss of power during the write of a root: the storage service takes the root before it, and persistence_check finds its note and its count](docs/screenshots/power_loss.png)

![Errors that diagnose: each case makes an error for real, and the line under it is the sentence of the error record that the kernel, the loader, a module or a service gave; the stack trace of a fault three calls deep](docs/screenshots/errors.png)

![The pointer pictures: each shape of the pointer theme of the system, in the dark form and in the light form at 24 and 48 pixels, with the lines of its hot spot](docs/screenshots/pointers_system.png)

The repository holds no picture of the same window with the pointer theme Posy's Cursor (CC BY-NC 4.0): it holds no file of that theme.

![The extended state of each thread: more threads than processors hold every ymm or zmm register, the x87 stack and MXCSR across kernel entries, one square for each register; and the cost of one empty kernel entry with xmm, ymm and zmm in use](docs/screenshots/extended_state.png)

![The return to a process: five children give the kernel a thread that the processor would refuse at its return, or flags that it must not keep; the kernel stops each one as its own fault, and the machine goes on](docs/screenshots/return_fault.png)

![The fault ring: a fault of a thread becomes a record for a handler thread of the process, which commits the page or gives Write back and lets the thread go on, lets it go on after a breakpoint, or stops the process with the report of a divide error; then a thread stopped, its registers read and written, and resumed; 36 cases, in child processes](docs/screenshots/fault_ring.png)

![The hall of fame: the people whose work inspired modus, each on a card with a portrait and its credit, or with no picture](docs/screenshots/hall_of_fame.png)

![The process heron: the heron of the mark held at a frame of its dash, in the form of the run, in whole square cells, with the lines of the cells and the cells that the frame changed](docs/screenshots/heron.png)

</details>

Run `nix develop -c modustool screenshots` for fresh desktop pictures. The command keeps each run in a dated folder under `~/Projects/kernel-devlog/`.

## What works

- A UEFI boot program loads the kernel module and the boot image, then leaves the firmware.
- In [Settings → Appearance](docs/FONTS.md#7-the-setting), choose a desktop theme. Give the console its own colors while it follows the desktop font.
- In [Settings → Keyboard](docs/FONTS.md#7-the-setting), set the repeat delay and rate for PS/2 and USB keyboards.
- [Test the desktop from USB](docs/INSTALL.md#usb-rehearsal) with USB and PS/2 keyboards without granting access to internal block devices.
- Connect a USB boot mouse and keyboard to separate ports before or after startup. See the [Acer test conditions](docs/INSTALL.md#first-boot-on-the-acer-swift-3-sf314-54).
- Use `shutdown()` to turn off a machine with a supported fixed ACPI S5 control.
- Run `modustool machine windows` in the development shell to resize all 16 windows, reopen the assistant twice, check the manual, Sound, Network and System in `settings`, Resources and Grants in `monitor`, and `inspect`, and capture each window.
- Open [System in `settings`](docs/TOOLS.md#saved-settings) with Ctrl+9. You can use the window while it reloads saved choices.
- In **Keyboard**, select a layout and type in the tester. The list marks the active layout and reports session-only changes.
- Run `modustool machine session` to compare resource counts across 160 window launches without rebooting.
- Run `modustool machine link` to open Sound and Network from the bar and verify a download across a disconnect and reconnect.
- Run `modustool machine power` to check recovery after an interrupted storage commit.
- Run `modustool machine round_trip <previous.img> <next.img>` for matching storage formats. For an unrecognized disk root, use `modustool machine refuse_disk <previous.img> <next.img>`.
- Use [the Formula module recipe](docs/LEX.md#a-formula-module-from-an-editable-tree) to build a debug module from a lexicon's source tree.
- Pin a replacement source in the parent [Lex](docs/LEX.md) file. Run `modustool pins check` to find missing or unused nested pins.
- Open [a development console](docs/LEX.md#open-a-development-console) with the modules of a loaded lexicon.
- Run `modustool lex search . collatz` to find an output by its description without building it. In the console, use `lexicons.search` on a loaded lexicon.
- Open a [nested console](docs/LEX.md#open-a-nested-console) with selected rights. Approve additional rights for one child.
- [Build the minimal boot image](docs/LEX.md#build-the-minimal-boot-image-offline) from installed modules without a network connection.
- Press F3 in Notes to record frame costs for typing, scrolling and resizing. See [the machine checks](docs/TOOLS.md). The check edits both ends of a note with 40,960 line breaks, reloads it and checks the scroll position after a version preview.
- If Notes reports a busy store, retry the note switch after the pending edit is saved.
- Keep typing while Notes wraps the text to a new window width. Resizing does not save a version.
- The kernel has one entry point. Each kernel operation is a command record in the kernel ring.
- Each process has its own address space and its own handle table. A process reaches only the objects of its handles.
- The root service loads all other processes in user space and grants their handles.
- The input service reads the keyboard and the mouse through granted ports and interrupts.
- You can type, click, drag and scroll in tiled Linux windows running Foot or Chromium.
- A block service drives a virtio disk with device memory and a message interrupt; its client gives the memory that the device reads and writes.
- The storage service keeps a private store for each process on the data disk: each change is one commit, and a stop of the machine never shows a part of one. The test process `persistence_check` finds its state after a restart of the machine, after QEMU was ended during its commits, and after its last root block was cut. `notes` keeps the notes of a principal with no save action: a change is a commit when the keys pause. An object is a tree of blocks of up to 4 TiB, and a block of zero bytes costs nothing; a process writes ranges and commits them in one step, and a commit hashes the blocks that it changed, never the whole object.
- The network: a frame service drives a virtio network device, and the network service gives a process an endpoint of UDP datagrams that reaches only the remote of its grant. The kernel has no network code.
- `modustool call <key> "monitor.processes()"` calls an export of a service of the running machine from the host, and prints the typed result: a table with its field names, a record, a text, or the sentence of its error record. The call goes over QUIC to the process `remote`, whose public key (`<key>`, in its window) the host pins; the client proves a key of its own, which a principal allows with `remote_allow(key)` in the console, and each call acts for that principal; the root service decides which services it reaches, and the console revokes its grant with `remote_disallow(key)` or `revoke("remote", "acts_for_principal")`. The test reads the place of the pointer from the compositor before each press, and waits for log records with typed fields through `log.records()`.
- `remote_display` sends the screen to a viewer on another machine over QUIC, as lossless screen pieces of the damage of the compositor, and takes its keys and its pointer when the principal allowed it: `remote_display_allow(key, "view")` or `"view_and_input"` in the console. The bar shows the mark `viewer` while a viewer is connected, and `remote_disallow(key)` ends the session. Run `nix develop -c modustool remote-session` to check the viewer protocol in memory. To check remote input and resizing in QEMU or reconnect to a running desktop, use [the headless viewer check](docs/TOOLS.md#the-headless-viewer-check).
- The debugger is a service, `debugger`: `debug("clock")` in the console attaches it to a process, then `break_at("fault::three")`, `stack(0)`, `locals(0, 0)`, `value(0, 0, "pair.next^.first")`, `step(0)` and `watch(...)` give tables with the procedures, the lines, the types and the variables of the debug objects. The root service gives the debug access by one rule over grants: a process with no grant can be debugged, a service cannot. The same exports are called from the host: `modustool call <key> "debugger.stack(0)"` (`docs/TOOLS.md`, "The debugger").
- `inspect` shows the address space, threads and stop report of a process. It also shows the modules that the root service loaded at start.
- The compositor owns the framebuffer. Each process draws into a surface in shared memory.
- The console is a normal process. A command is a typed function: `hash("abc")`, `start("life")`, `processes()`. A command gives a result and never prints: the console draws a number, a text, a record, a table, a handle, bytes or an error, each with its own drawer, and a line filters the table of a built-in command as the table of an export: `where(grants("notes"), state = "held")`. The log records of the processes that a line calls show under the line.
- The line of the console has a caret, a completion list that opens while a line is typed (a fuzzy match over the commands, the exports of the descriptions, the services, the variables, the modules), the signature of the call at the caret, and a history of 256 lines with Control-R and Control-S (`docs/CONSOLE.md`).
- `load("math")` loads a module: its exports become commands. The module describes them: the tool makes each description from the source (parameter names, types, help).
- `isolate("probe")` runs a module in a sandboxed process with no handle. The same calls go through a ring. A module that faults, loops or tries to stop the machine does not harm the console.
- `rings` shows communication between processes: six processes pass records through six rings in shared memory. Stop one process: its records wait in the ring. Start it again: they continue.
- `threads` shows several threads in one process: four threads draw in one surface, each with its own kernel ring. The kernel preempts them. Key `3` stops one thread.
- `rights` shows the rights on handles: the process holds the machine with Inspect and the boot image with Read, and the kernel refuses each operation that needs another right.
- `origin` shows revocation: the kernel keeps the handle that each handle and each mapping came from, and a process takes back what came from a handle that it holds. `revoke("monitor", "machine")` in the console ends one grant of a process that runs.
- `budget` shows the budgets: no object comes from nothing. The process creates memory and threads until its budget cannot pay, and each page returns when it frees them. `memory()` shows that the budgets hold all the free pages.
- `frames` shows paging as a tool of the system: a page gets its page frame at its first use, and the budget paid at creation, so no access fails; processes of one module map one memory object for its code, and a write to it is a page fault.
- `limits` shows the limits of a budget: processor time and log records for each second. The kernel counts the time with the cycle counter and stops a thread at the limit of its budget.
- `processors` shows several processors: the kernel says that four processors run threads of one process at the same time, and the same picture takes less time with 2 and 4 threads.
- `locks` shows the locks of the kernel, split by data: four processes that work on their own objects enter the kernel 3.5 times as often as one, and the window gives the waits of each lock and the frame cache of each processor (a stack of free frames that pages on first use take with no frame lock).
- `address_space` shows a process that drives its own virtual memory: 1 GiB of addresses in one mapping that pays only the pages that it commits, pages that return to the budget at once, a protection change with its shoot-down, a guard page, and large pages.
- `scheduler` shows the scheduling strategies, which the machine changes while it runs: two threads that wake each other on a busy machine make about 80 wakes in one second under round robin and more than 300 000 under EEVDF, and the weights 1, 2 and 4 give shares of about 4, 7.5 and 13.5 %. It also writes the weight and the request of threads that run, through the machine handle, and checks that the written weights order the shares.
- `workers` shows the lock and the word wait: four threads take tiles from one queue. Four threads add to one number: with the lock no addition is lost, with no lock millions are lost.
- The pointer has pictures in a format of the system (`docs/POINTERS.md`): the tool converts the Xcursor theme Posy's Cursor from an input of the development shell, and a theme of the system drawn from outlines with smooth edges; each is a resource of the boot image with its hash. A release image holds the theme of the system only. The compositor chooses the shape from what is under the pointer (a title bar, a close button, a text input) and blends its picture at its hot spot; a process asks for a shape over its own surface. `pointers` shows each theme.
- A process that faults stops alone. The system continues.

The guides below give the details. `docs/DEMONSTRATIONS.md` says what the test shows of each property, and `ROADMAP.md` gives the planned work.

## Documents

| File | Content |
|---|---|
| `docs/PROPERTIES.md` | The 25 properties that the system is built on: each rule, what it forbids, what it costs, and its state |
| `docs/COURSE.md` | Practical course on modus: why it exists, daily Lex console commands, the five ways to run code, declarative plans with trusted consent, record streams, and the full application lifecycle |
| `docs/COURSE_BUILDING.md` | Practical course part 2 on modus: sandboxed `compile_c`, iterative lexicons, reproducible `lexicon.lex` recipes, in-OS QUIC cache publishing, verification, and versioned builds |
| `docs/ARCHITECTURE.md` | The systems of the kernel and of user space, what each owns and how they connect; then the inside of the kernel: its locks, the virtual memory of a process, the extended state, the return to a process, kernel events |
| `docs/MODULE_CONTRACT.md` | The module format, the loader, the call form (direct, isolated, from the host), the types, the context of a process, and the errors that diagnose |
| `docs/TOOLS.md` | The developer tools, and what each one reads |
| `docs/SITE.md` | The site of the system: what `modustool site` writes, and where each part of the page comes from |
| `docs/glossary/` | The terms of the project, one file for each group. One term per concept: its short definition, then what it is for, how it works, and what it is not |
| `docs/DESIGN.md` | The design rules: how a process of the system looks. The boot display is the model |
| `docs/WRITING.md` | The words of the system: what an error sentence, a notification, a dialog and a setting say, and in which form |
| `docs/POINTERS.md` | The pointer pictures: Xcursor, hyprcursor and the others; the format and the manifest of the system; the license of the Posy theme |
| `docs/TRUSTED_BOOT.md` | The trusted boot: what verifies what at the start, with which key; the signing key; the measure; what each layer does not protect |
| `docs/INSTALL.md` | The disk image of a release: its files, their verification with the tool or with OpenSSL, the write to a USB key, and the start with Secure Boot on or off |
| `docs/DEMONSTRATIONS.md` | For each of the 25 properties: what the machine test shows, the picture, and what no test shows yet |
| `docs/PRINCIPALS.md` | The principals: the machine, account and session selection, its unlock and its lock, the session of each process, the store of a principal, and what is not built |
| `docs/ASSISTANT.md` | The assistant: a window where a principal asks an agent on the host for help, the acts that it proposes, and the acts that wait for the principal on the trusted display |
| `docs/CONSOLE.md` | The line of the console: the caret, the completion list, the history and its search, the colors of the code |
| `docs/LEX.md` | Lex, the language and runtime of modus: the grammar, values, pipes, declarations, plans, lexicons, GitHub release archives, pinned builds and offline reuse, record stream short forms, evaluation diagrams, and errors |
| `docs/CRYPTOGRAPHY.md` | The cryptography of QUIC and TLS 1.3: which proven code the system takes, and how it checks it |
| `docs/STORAGE.md` | The stored data: objects, trees and stores; what a process reaches, the format on the disk, and the steps that are not built |
| `docs/FONTS.md` | The text of the system: the vector font, the grid fit, the subpixel bands and the cache of the glyphs |
| `docs/INTERFACE.md` | The interface package of the processes: the draw records, the damage, the layout, the input and the focus |
| `docs/NETWORK.md` | Network services, TCP name grants, DNS servers from DHCP, HTTP body streaming, single-use HTTPS grants, redirects, archive pins, file downloads by hash, offline reuse, the signed desktop trust store built by Lex, Git branch pins, submodule commits, LFS pointers and offline verification, public GitHub release verification, link tests, certificate path checks with the Mozilla trust store and TLS 1.3 for HTTPS sources |
| `docs/QUIC.md` | QUIC version 1: packet protection, TLS 1.3, the transport of a connection, the server and the connection list in `remote` |
| `docs/RANDOMNESS.md` | Where a process gets random bytes, and how the system measures the strength of its seed |
| `docs/REPRODUCIBLE_BUILD.md` | One source gives one module: the build, and the threads of the compiler |
| `docs/SCHEDULING.md` | The scheduling strategies: what the system takes from CFS, EEVDF and `sched_ext`, and how it changes strategy while it runs |
| `docs/SIMD.md` | Which procedures compute with vectors, in which form, and how to measure each one |
| `docs/SOUND.md` | Sound: how a process plays samples at the time that it names, what the sound service refuses, and how the test hears the tone |
| `CHANGELOG.md` | What each release brings, newest first. `changelog.d/` holds the changes that are not in a release yet |
| `ROADMAP.md` | The planned work, in the sections Now, Next and Later, then Maybe for what is not decided: what each work gives the user |
| `docs/research/` | Research notes with sources, and video transcripts |
| `src/md/README.md` | The intent of each part of the system, by the standard of [srcmd.org](https://srcmd.org): why a part has its form, the forms that were refused, the subtle points. An overview of the system and a file index. Read it before a change of the code |
| `CONTRIBUTING.md` | How to contribute: the proof and the sources that each contribution brings, the use of AI, and who decides |

## Code

| Folder | Content |
|---|---|
| `src/boot/` | The boot program (UEFI) |
| `src/modulus/` | The kernel, `modulus`. It imports the contract packages and its kernel parts only: the tool checks each of its imports before each build. A folder under it is a kernel part (`modulus:`): a pure package with host tests that the kernel alone compiles in, through the source library `modulus` (`-collection:modulus=src/modulus`). `iommu` (the ACPI tables, the registers, the table entries, the descriptors of the queue of invalidations, the commands and the event records, and the interrupt entries of the IOMMU of Intel and of AMD), `acpi_processors` (the list of the processors in the ACPI table APIC, and why it gives none), `debug_exception` (the decision on a debug exception that a hypervisor gave again), `processor_counters` (the counter plan of each vendor and the trial of its registers), `stolen_time` (the steal-time record of KVM and the charge without the stolen time), `time_base` (the frequency of the cycle counter that the processor states, and the bound of a wait for a register), `delivery_count` (when the tick writes the count of the bytes and the interrupts that a device did not take), `replay_filter` (the filter of input points for record and replay) |
| `src/runtime/` | `memory.asm`: the copy and the fill of every module, of the kernel and of the boot program (`copy_bytes_without_overlap`, `copy_bytes_with_overlap`, `fill_bytes_with_value`), with its host tests |
| `src/library/` | The two source libraries of the modules: `modus` (`-collection:modus=src/library/modus`, the public library that ships in the SDK) and `internal` (`-collection:internal=src/library/internal`, internal single-module parts). A source imports `"modus:contract/ring"`, `"modus:system"` and, in one module of the system only, `"internal:storage/storage_tree"`. A module outside the repository imports `modus:` with the same lines and gets no `internal:`, and `modustool module-build` builds its module |
| `src/library/modus/contract/` | The contract packages (`modus:contract/`): what two parties agree on. `operation` (the kernel operations), `boot_info` (the record from the boot program to the kernel), `module` (the module format and the loader code), `store` (the format of the data disk), `palette_table` (the entry table and the ring between the palette provider and the palette), `pointer_pictures` (the pointer theme file and its validation), `draw_record` (the draw record of a frame, the fields of each kind, and the border that refuses a record past its bounds), `blake3` (the hash), `ring` (two queues in shared memory, and the shared queue), `isolated` (the isolated call), `font_characters` (the characters that each font of the system draws, and their character index), `settings` (the settings page of the principal), `date` (the date page: the date of the time 0 of the system), `system_description` (the signed list of the hashes of the system, and its checks), `replacement_list` (the replacement rows of the boot image, each signed over two hashes and a scope), `start_grant` (the list of what the root service gives a process by its name, and the name of each one), `root_ring` (the commands of the root ring, their words, the border that refuses a word that names no command, and who sends each command), `start_list` (the start list and the machine parts page that a start policy reads, and the border of each), `enum_word` (the one conversion of a word into a member of an enumeration), `bridge_requester` (the rule of a bridge of PCI that gives the devices behind it one requester, which the kernel and the root service share) |
| `src/library/modus/` | The support packages (`modus:`): what two modules or more compile in, or what a program outside needs. `system` (kernel operations, text, loader, grants, services), `graphics` (drawing, and the table of the design rules: the color tokens of the dark and the light appearance), `appearance` (the rule of the day of the setting `appearance`), `interface` (the elements of the windows as draw tables, the damage by difference), `vector_font` (the vector font: a reader of TrueType outlines, a rasterizer in fixed point with subpixel bands), `display` (the protocol of the compositor), `terminal` (the terminal ring), `console_results` (the drawers of a result, which the console and the assistant use), `bootscreen`, `relay` (the records of the `rings` demonstration), `twins` (the modes of the process `twin`), `cryptography_primitives` (the code of the exports of the module `cryptography`, for host programs) |
| `src/library/internal/` | The internal parts (`internal:<module>/`): what one module alone compiles in, with its host tests, in a folder named by the module. `compositor/bar` (the names of the modules and the places of the bar and of its menus), `compositor/palette` (the panel of the palette: its state, its entries, their ranking, its keys, its results and its draw records), `compositor/clipboard` (the keys of the clipboard and the answers of a window that the compositor takes), `compositor/quality` (the quality profile, the least and the median of the last times, and the table that ties a key to the frame that shows it), `assistant/conversation` and `assistant/result_lines` (the conversation of the assistant and the lines of the result of an act), `storage/storage_mount`, `storage/storage_object`, `storage/storage_tree` and `storage/storage_retention`, `manual/information`, `input/keyboard_layout`, `root/replacement_signature`, `assemble/assembler` (a text of x86-64 assembly into the parts of a module file), and others. The compiler refuses `internal:` in the kernel and in an outside module, and the tool refuses an import of an internal part from another module |
| `src/modules/system/` | The root service, the device services, the shared services, the desktop and the tools of a principal: `root`, `start_policy`, `input`, `compositor`, `console`, `terminal`, `storage`, `network`, `manual`, `edit`, `monitor`, `log`, `debugger`, `inspect`, `host`, `boot`, `pages`, `assemble` (the assembler: the first program that writes a program), `c_compiler` (the C compiler: `chibicc`, ported, whose text the assembler takes) |
| `src/modules/applications/` | The programs of a principal, each a window for the work of the principal: `assistant`, `notes` |
| `src/modules/libraries/` | The modules with no entry that other modules import: `drawing` (the damage and the draw of a window), `cryptography`, `math`, `calendar`, `text_rendering`, `interface_module`; and the utility modules of the record streams, which run as processes: `merge`, `filter` |
| `src/modules/demonstrations/` | The modules that each show a property to a principal: `plasma`, `life`, `paint`, `fault`, `hall_of_fame`, `heron`, `rings`, `node`, `threads`, `workers`, `rights`, `origin`, `budget`, `limits`, `processors`, `locks`, `locker`, `scheduler`, `address_space`, `frames`, `twin`, `flow`, `crowd`, `clock`, `tally`, `pointers`, `browser` |
| `src/modules/tests/` | The test modules, which only a machine test starts or imports: `probe`, `flood`, `shortage`, `debug_target`, `test_callee`, `test_caller`, `persistence_check` |
| `src/outside/` | The works of others in C that a module compiles in, one folder each: its license, the patches of the system, its entry and the thin libc. The flake fetches the source of the work at one commit: `chibicc`, in the module `c_compiler` |
| `resources/` | The sources of the resources of the boot image: the pointer manifests (`resources/pointers/`), the ASCII subsets of the seven candidate vector fonts with their licenses (`resources/fonts/`, `docs/FONTS.md`), and the test signing key, whose private key is published (`resources/keys/`) |
| `tools/modustool/` | The modus tool: all the automation of the project |

## Use

Try the latest signed release image in a local QEMU virtual machine without compiling the toolchain:

```
nix run github:sachahjkl/modus#try
```

To build and run from source, enter the Nix development shell (which pulls the prebuilt toolchain from the public binary cache configured in `flake.nix`):

```
nix develop --accept-flake-config
modustool run
```

| Command | Action |
|---|---|
| `build` | Build `kernel.module` (0-SIMD verified), all freestanding `src/modules/` in parallel with BLAKE3 caching, signed `build/boot.image`, `BOOTX64.EFI`, and UEFI FAT32 `build/boot_volume.img` purely with Formula (zero Odin) |
| `boot-run` | Resolve the ordered modules in `images.lex`, sign the UEFI image and verify five boot milestones in headless QEMU. |
| `machine console` | Resolve the serial console in `images.lex`, verify its signed files and run 12 commands in headless QEMU. |
| `machine development` | Build and run two versions of a process offline on the ordinary desktop. Assemble its unsigned payload. Compare the image and system description byte for byte with the host files. |
| `browser-machine boot --release` | Build the browser desktop from Lex and check its WebAssembly boot in Node. |
| `browser-machine console-boot --release` | Build the browser console from Lex and check the answer on COM2. |
| `build desktop --release` | Resolve the desktop module recipes and resources in `images.lex`. Verify the signed image before writing the UEFI volume. |
| `machine formula --debug` | Rebuild Formula twice. Rebuild the console modules, kernel, signed image, `BOOTX64.EFI` and FAT32 volume on modus. Check the reference hashes and compare the final disk byte for byte. Boot the volume written by modus. |
| `machine native_desktop --debug` | Build Formula from `hex0` on modus. Boot the first desktop and rebuild it. Compare both disks byte for byte. Boot the second desktop and check Clock, two sizes of Trame, Notes, Files and the first frame of Doom. |
| `machine linux <desktop.img> <guest.img>` | Boot a desktop volume with a temporary overlay on a MODUSLNX disk. Check automatic login, the result of `uname` over hvc0 and clean shutdown. Requires nested AMD SVM. |
| `machine linux_pack <guest-folder> <new.img>` | Pack the kernel, initrd, command line and root filesystem from `nix build .#modus-linux-guest`. Use `result` as the guest folder. |
| `machine linux_graphics <desktop.img> <guest.img>` | Run `modus-foot` on the packed guest. Check the title, tiled terminal and keyboard input. Requires nested AMD SVM. |
| `machine linux_chromium <desktop.img> <guest.img>` | Run `modus-browser` under Cage. Check a local page before and after typing `1234`. Requires nested AMD SVM. |
| `bootstrap-verify c-compiler` | On the host, compile the pinned C compiler twice. Compare the image, rebases, segments and entry offsets. |
| `machine recipes --debug` | Build `calendar`, `agenda`, `math`, `drawing` and `c_compiler` on modus. Check the source trees, dependencies, module bytes, debug data and cache hits. |
| `machine stages --debug` | Build Formula and TinyCC from `hex0` on modus. Run code from mescc and TinyCC and verify the cached stages. |
| `machine mescc --debug` | Build and run the first AMD64 function from C inside modus, starting at `hex0`. |
| `cache-formula verify --endpoint=IP:PORT` | Check the signed compiler realisation against the last machine run. |
| `cache-modules verify --release --endpoint=IP:PORT` | Resolve every release image module from Lex and check its signed tree without a local build disk. |
| `cache-modules publish --release --endpoint=IP:PORT --signer-key PATH` | Verify published module trees and sign only missing recipes. |
| `build desktop --release --installed PATH` | Include signed module trees for offline use. Create the file with `cache-modules verify --release --endpoint=IP:PORT --out PATH`. |
| `cache-libraries build DIR NAME... --release` | Compile pinned C sources in isolated Lex recipes. Use `publish` to sign the trees and `verify` to read them back. |
| `cache-libraries native DIR NAME --release` | Compile any of the nine C libraries in lexpkgs from pinned sources in two fresh machines. Test the exports and compare the modules. |
| `bootstrap-verify` | Check `hex0` through `cc_amd64` on the host. Separately, rebuild Formula, compare the system files, check the Lex cache and boot the rebuilt image. |
| `module` | `module <name> with_checks\|without_checks with_debug_information\|without_debug_information [compile\|convert]`: build one module of the table, or run one of its two steps alone (the parallel build runs it for each step) |
| `module-build` | `module-build <folder> [--system <folder>] [--out <folder>]`: build one module from a folder of another project, with its file `module.lex` ("Build a module of your own", below) |
| `cache-serve` | `cache-serve --dir <folder> [--listen <host:port>] [--signer-key <path>] [--authorized-key <path>] [--status-listen <host:port>] [--endpoint <host:port>] [--site <address>]`: serve an object cache of objects and signed realisations, and with `--status-listen` its page and `status.json` Open [package search](https://cache.modus.systems/search) to find packages by name, alias or task. |
| `module-disk` | `module-disk <disk file> <module file> ...`: write a data disk whose store of the module files holds the module files; a machine with that disk starts each one with `start_from_disk` |
| `volume` | `volume <name>`: build one boot volume (the build runs it for each boot volume that it must build, several at once) |
| `run` | Build, then start the machine under QEMU, with the log of the kernel on the terminal of the host |
| `test` | Build, start the machine, act as the input (keys, pointer), check the log, save pictures |
| `machine doom <desktop.img>` | Start a Freedoom level. Check the 1280 × 800 scene and camera perspective from screenshots. |
| `machine kino <desktop.img>` | Fly through a Freedoom map in Kino. Check the camera and visit all 36 maps. |
| `screenshots` | Boot the desktop without a window. Capture Clock, Trame, Notes, Files and Doom in `~/Projects/kernel-devlog/<UTC-date>_<time>/`. Decode each PNG and check shutdown. |
| `film [terminal \| palette \| heron \| boot \| desktop \| console \| program]` | Build, start the machine, film a scenario while it types, write `build/films/<name>.mp4`, `build/films/<name>.webm` and the film cues `build/films/<name>.cues`, and `docs/films/<name>.webm` when a news entry names the film (not a test; no argument: the terminal) |
| `font` | Convert the BDF file of the font to `src/library/modus/graphics/font.fm` |
| `pointers` | Convert the pointer manifests of `resources/pointers/` to pointer theme files in `build/pointers/`, and print a table of each theme (`build` does it too) |
| `vector_fonts` | Subset the candidate vector fonts to `resources/fonts/`, and draw the picture of the choice `build/fonts/candidates.png` |
| `portraits` | Convert each picture of `resources/hall_of_fame/CREDITS.md` to the pixels of a portrait in `src/modules/demonstrations/hall_of_fame/portraits/` |
| `mark` | `mark still`, `frame`, `animation`, `tile_map` or `table`, with `--variant smooth\|cells`, `--cell <pixels>`, `--scheme dark\|light`, `--format png\|ico\|svg\|apng`: make one file of the mark; `mark uses` prints each file of the mark and its variant |
| `repeat` | `repeat <module> <count>`: build one module again and again, and count the distinct modules, LLVM IR files and objects; `repeat all <count>`: every module and the boot program, one row each. Each distinct result is kept in `build/different_builds/` |
| `check` | Validate `CHANGELOG.md`, `changelog.d/`, `ROADMAP.md`, all doc source path spans, all 191 `module.lex` manifests, and zero `.odin` files in the repository |
| `test` | Run all native `*_test.fm` unit test suites across `src/modules/`, `src/modulus/`, `src/runtime/`, `src/library/`, and `tools/modustool/tests/` in parallel |
| `bench` | Measure static check speed, BLAKE3 throughput, thread pool dispatch, warm incremental rebuild time, and binary sizes |
| `site` | Write the site of the system in `build/site/`: one page from the documents, the pictures and the logs of the last machine tests (`docs/SITE.md`) |
| `release` | `release image`: with the keys of the publisher only, build the release volume and write the compressed GPT disk image, `SHA256SUMS.txt` and its release signature in `dist/`; `release tag-check <tag>`: check that a tag names the release number (`docs/INSTALL.md`) |
| `verify` | `verify <image> SHA256SUMS.txt`: check the release signature of the checksum list, then the SHA-256 of the image |

`nix flake check` runs the formatting hooks and `check`. The check workflow runs it at each push; the release workflow publishes the files of a release at each tag `v<release number>`.

In the machine, type `help()` in the console. The button "start" of the bar opens the menu that starts processes.

### Build a module of your own

A module can be written in a folder of another project, with no copy of the sources of the system.

- Clone this repository, and build it: `nix develop -c modustool build`.
- In a folder of your project, write one Formula module. Import the packages of the system from the source library: `import "modus:system"`.
- In the same folder, write the file `module.lex`, the description of the module: its name, its line of help and its form.

```
{ name = "my_process", about = "Shows the rows of a table", form = .Process }
```

Then build the module, in that folder. `~/modus` is the clone of this repository:

```
export MODUS_SYSTEM=~/modus
nix develop ~/modus#module -c modustool module-build .
```

The tool writes `build/my_process.module` and `build/my_process.debug` in the folder, and prints the hash of the module. The other fields of `module.lex`, as `imports` and `defines`, are in `docs/TOOLS.md`, "A module from a source outside the repository". The tool does not yet put such a module in the boot image of a machine.

## Licences

The reuse list of `docs/PROPERTIES.md` names each work of others that the system ships or copies, with its SPDX license and its license file; `modustool check` compares it with the repository. The paragraphs below say the same for a reader.

The default font is Paper Mono, with its SemiBold for the titles (SIL Open Font License 1.1), as subsets in `resources/fonts/`: the characters with a character index, and the box-drawing characters, the block elements and the five Greek letters past them; the other candidates are there with their licenses (`OFL.txt`, `BITSTREAM_VERA_LICENSE.txt`, and a `.license` file for each). The fallback font is Spleen 8x16 by Frederic Cambus, BSD 2-Clause. See `src/library/modus/graphics/FONT_LICENSE`.

The portraits of the `hall_of_fame` module are in `resources/hall_of_fame/`. `resources/hall_of_fame/CREDITS.md` gives the source, the author and the license of each one: four are under a free license (CC BY 3.0, CC BY 4.0, CC BY-SA 4.0, CC0), and one is a credited frame of a video, all rights reserved by its producers. The process shows the author and the license under each portrait.

The default pointer theme, when the build has it, is "Posy's Cursor" by Michiel de Boer (Posy), http://www.michieldb.nl/other/cursors/, in the Linux port of simtrami, https://github.com/simtrami/posy-improved-cursor-linux (version 1.6, the package `posy-cursors` of nixpkgs), under CC BY-NC 4.0, https://creativecommons.org/licenses/by-nc/4.0/: non-commercial use only. The repository holds none of its files: the build in the default development shell fetches it and converts it (the sizes 32 and 64, no pixel changed). No release image holds it: a release image has the pointer theme of the system only. The process `pointers` shows the attribution. The pointer theme of the system (`resources/pointers/system.manifest`) is under the license of the repository.

The cryptography of `src/library/modus/cryptography` is taken from Odin's `core:crypto`, under the zlib license of Odin, with the field arithmetic of fiat-crypto under BSD 1-Clause. Each module also holds the runtime of the Odin compiler, under the same zlib license (`src/library/modus/cryptography/LICENSE.odin.txt`).

The module `c_compiler` holds `chibicc` by Rui Ueyama, https://github.com/rui314/chibicc, at one commit with the patches of `src/outside/chibicc/patches`, under the MIT license (`src/outside/chibicc/LICENSE`). The repository holds its license and the patches, and no file of its source: the flake fetches it.

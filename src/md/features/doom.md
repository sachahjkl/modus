# Native Doom (`doomgeneric`) on modus

Run native Doom (`doomgeneric`) directly on `modus` as a confined window module, with no POSIX layer and no guest machine. The module combines an Odin shell with freestanding C engine sources (`outside_source`) in one position-independent module binary.

The vector form follows [`docs/SIMD.md`](../../../docs/SIMD.md), "1. The rule of the same bytes". Optional sound and missing hardware follow [timed_stream.md](timed_stream.md) and [missing_hardware.md](missing_hardware.md). Browser execution follows [browser_machine.md](browser_machine.md).

## The constraints

- **No foreign interface.** The engine compiles against a freestanding C runtime shim with no POSIX headers, no file paths, and no global file system.
- **No host imports.** The Odin shell imports `base:` and `modus:` packages only.
- **Byte-for-byte identical SIMD.** The SSE2 palette-to-BGRA32 blit keeps a scalar twin that produces the same bytes for every input.
- **No unbreakable input capture.** Opt-in pointer lock hides the desktop cursor and routes relative motion, while `Super` always releases lock and the bar shows the active lock indicator.
- **Independent clocks.** Simulation and sound advance at 35 Hz. A separate frame clock interpolates the camera between tics.
- **Bounded memory and storage reads.** WAD data streams through `storage.read_range` in 56 KiB chunks inside the storage call region limit, with no hidden copies.
- **Doom that starts.** A principal starts `doom` from the start menu and plays with no setup: no WAD to find, copy or grant first.
- **No ambient access** ([`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "20. No ambient access: the other holes to close"). `doom` reads the shipped game data through a grant of its start grant set, never through a search of the image.

## The chosen form

### Module structure and build

The Doom module pairs a small Odin shell with freestanding C `doomgeneric` sources compiled into the same module. The Odin shell owns the window lifecycle, event loop, timing, storage reads, palette conversion, and optional sound output. The C engine calls a small set of `cdecl` bridge procedures implemented in Odin (`DG_Init`, `DG_DrawFrame`, `DG_SleepMs`, `DG_GetTicksMs`, `DG_GetKey`, and WAD read hooks).

### Perspective at 1280 × 800

The renderer samples columns and spans on a 1280 × 800 grid. The view and the output window have independent dimensions. WAD patches, menus, wipes and the status bar keep their 320 × 200 coordinate space. A coverage mask distinguishes opaque overlay pixels from the scene, even for palette index zero. A wipe takes a logical snapshot. A normal frame retains all sixteen scene samples per logical pixel.

Pitch rotates the view rays. The BSP needs vertical columns, so draw a wider level view, then reproject it before drawing the foreground. All rays on one output row share the same forward component. This gives one source row and a constant horizontal step. Fit the source frustum to the rotated corners. Limit pitch to one eighth turn either way so every ray stays in the forward half-space. A horizon shift alone keeps walls parallel and fails this projection.

The C engine supplies column and span coordinates. Formula runs the pixel loops and the row reprojection so the native C compiler needs no optimizer. Both sides use the same packed texture coordinates.

On `amd64`, the blit converts pixels in groups of four using `#simd[4]u32` stores from `base:intrinsics`, with a scalar twin for tail pixels, non-`amd64` targets, and host reference tests. Host tests compare both forms across widths 0 to 67, unaligned offsets, and guard words.

### Frame pacing

The shell requests up to 120 frames per second. It advances the engine by whole tics and passes the fractional remainder to the renderer. The camera interpolates position, facing and pitch. A level change or a teleport snaps the view to the new pose. Menus and transitions retain the original clock.

### Chunked 56 KiB WAD reads

The storage service transfers object bytes inside a 64 KiB call region. The shell reads WAD data from its granted store with `storage.read_range` in 56 KiB chunks (`57_344` bytes, leaving headroom for call framing metadata) into a caller-supplied arena buffer. No global path or POSIX `fopen` exists.

### The game data that ships: Freedoom Phase 1

The boot image ships Freedoom Phase 1 (`freedoom1.wad`, BSD-3-Clause, 28 795 084 bytes in Freedoom 0.13.0) as the object `freedoom/freedoom1.wad` of the image tree ([objects_by_hash.md](objects_by_hash.md)). The build takes it from the package `freedoom` of Nixpkgs (the variable `MODUS_FREEDOOM_WAD` of the flake) and refuses a file that does not start with `IWAD`. The start grant set of `doom` holds `Read_Only_Trees` with the one tree `freedoom`, beside `Store` and `Sound_Device`.

At its start, `doom` chooses its WAD in this order:

1. The first IWAD of its private store, in the order `freedoom1.wad`, `doom1.wad`, `doom.wad`, `freedoom2.wad`, `doom2.wad`. A WAD that the principal put there wins over the shipped one.
2. The shipped object `freedoom/freedoom1.wad`, which `doom` maps read-only with `storage.map_object`. The engine reads the mapped pages in place: it never writes into a WAD.
3. With neither, the window says that no WAD was found.

The log fact `doom: WAD <name>, <size>` names the choice.

**The cost.** The image grows by the size of the WAD: about 29 MB, from 41.1 MB to about 70 MB for the test image, and from 38.4 MB to about 67 MB for the release image. The boot program reads and hashes these bytes at each start. The storage service copies the object once, at the first map, into one read-only memory object that each `doom` maps; it evicts that copy when no process holds it. Only the main boot image and the release image hold the WAD: the test images that never start `doom` stay at their size.

**Why the image, and not a powerbox import.** A powerbox import gives a grant that follows an action of the principal, but the principal of a new machine has no WAD to choose: the import alone leaves "Doom that starts" unmet. A grant of a read-only tree in the start grant set reaches only `doom`, and gives it no other object of the image. A principal who wants another IWAD still puts it in the private store of `doom`.

### Right-click delivery and opt-in pointer lock

Right-clicking over a window surface delivers `display.BUTTON_RIGHT` to that window. Right-clicking on empty desktop background still opens the desktop context menu. Right-clicking on a window title bar raises the window without sending out-of-surface coordinates.

First-person turning needs relative motion without cursor clamping at window or screen edges. The display contract adds `Command.Pointer_Lock` with closed `Pointer_Lock_Mode` (`Release = 0`, `Acquire = 1`). It also adds `Event_Kind.Pointer_Delta` with signed `(dx, dy)` relative motion. Lock transitions report `Event_Kind.Pointer_Lock_Changed` with closed `Pointer_Lock_Reason` (`Window_Request`, `Super_Key`, `Focus_Lost`, `Refused`).

- Only the focused window can acquire pointer lock. Acquisition fails while any desktop modal, menu, palette, popover, or keyboard mode is open.
- While locked, the compositor hides the desktop cursor and shows `Pointer locked (Super)` in the bar.
- When a window ring is full, the compositor coalesces relative deltas by summing `(dx, dy)`.
- Non-system keys (`Escape`, `Alt+Tab`, `Ctrl+C`, `Ctrl+Shift+Arrow`) go directly to the locked window.
- `Super` and `Ctrl+Shift+Escape` always release pointer lock and restore the cursor. Trusted modals always take priority and release pointer lock.
- Focus changes, workspace switches, minimize, window close, and session reset release pointer lock automatically.
- The browser machine page provides a `Lock pointer` button using the browser Pointer Lock API. While locked, it forwards raw `movementX` and `movementY` deltas without breaking 1:1 desktop cursor mode.

### Optional sound on soundless machines

Some machines lack a virtio sound device, such as the browser machine or default QEMU without `virtio-sound-pci`. On those machines, the root service logs one line and starts a `Sound_Device` process without sound handles instead of refusing launch. A second concurrent holder on a machine with a sound device is still refused with `Callee_Busy`. The Doom shell checks `ctx.handles[timed_stream.GRANT_RING]` and runs silent when the handle is 0.

### Machine verification

The headless test enters a level and measures color changes along a row of the game tile. A nearest-neighbor enlargement of 320 pixels cannot produce 320 transitions. The test compares the same wall in four views. Its displacement must change sign and return to zero. Super releases pointer lock before the test switches to the console.

## The refused forms

| Form | Why refused |
|---|---|
| Running Doom inside a Linux guest | A guest hides native display, input, storage, and timing costs behind a foreign kernel. |
| A POSIX `stdio` / filesystem shim | Contradicts no global file system and no foreign interface. |
| Unconditional cursor capture or `Escape` to unlock | Unbreakable capture violates no ambient control, and Doom uses `Escape` for its in-game menu. |
| Replacing pending `Pointer_Delta` records on ring full | Replacing relative deltas drops turning motion; coalesced deltas must sum `(dx, dy)`. |
| A WAD found by a search of the whole image (the grant `Image`) | Gives `doom` every object of the image; the read-only tree `freedoom` gives it one object. |
| The script-font path for the WAD (an object named by the plan, on the data disk or in the object cache) | A new machine has no data disk content and no cache key: the principal must set up the machine before the first game. |
| A powerbox import of a WAD as the only source | A new machine has no WAD to choose; the import does not make Doom start with no setup. |
| A copy of the shipped WAD into the private store of `doom` at the first start | Pays the 29 MB a second time on the data disk of each principal, and needs a data disk. |
| Simulating a fake sound device when hardware is absent | Contradicts the rule that absent capabilities are never simulated; omitting the handle makes absence explicit. |

## Subtle points

- **Game key combinations conflict with desktop shortcuts.** Doom uses `Ctrl` to fire, `Shift` to run, `Alt` to strafe, `Tab` for the automap, and arrows to move. Passing non-`Super` combinations straight to a pointer-locked window prevents accidental window snapping, workspace switches, or task switching during play.
- **Matching `Super` release must be swallowed.** When `Super` press exits pointer lock, its matching key-up event must not leak into the newly unlocked window.
- **The shipped WAD is read-only memory.** `storage.map_object` gives `doom` the right Read only. The engine keeps the WAD as `const` bytes; a write into a lump faults `doom`, and is a fault of the engine.
- **The storage service pays the copy.** The copy of the shipped WAD comes from the budget of the storage service, not from the budget of `doom`. The default budget row of `doom` keeps the room for a WAD of the private store, which `doom` reads into its own arena.
- **Stale `Pointer_Delta` on lock exit.** Any pending coalesced delta in the compositor's window queue is cleared when lock ends so unlocked windows do not receive late relative deltas.

## State

Built:
- Window right-click routing with empty-desktop, bar, overlay, and window-frame guards.
- Opt-in `Command.Pointer_Lock`, summing `Event_Kind.Pointer_Delta` coalescing, and `Event_Kind.Pointer_Lock_Changed`.
- Compositor pointer-lock state machine, `Pointer locked (Super)` bar mark, `Super` and `Ctrl+Shift+Escape` release, and game shortcut bypass.
- Browser machine optional pointer lock, optional `.Sound_Device` silent launch on soundless machines, and `qmp_key_state_command` for held keys.
- Freedoom Phase 1 in the main and release boot images as `freedoom/freedoom1.wad`, the read-only tree `freedoom` in the start grant set of `doom`, the WAD order (private store, then the shipped WAD), and the part `doom` of the machine test, which starts `doom` from the start menu with an empty data disk.
- Native `doom` application module (`src/modules/applications/doom/` + `src/outside/doomgeneric/`): pinned `doomgeneric` C engine with limit-removing patch, freestanding thin libc, zero-copy memory-mapped WAD loaded at startup via 56 KiB `storage.read_range` chunks, SSE2 `#simd[4]u32` palette-to-BGRA32 blitter with byte-identical scalar twin, 35 Hz simulation with interpolated presentation, WASD/arrow/mouse pointer-lock input, optional 48 kHz stereo DMX SFX mixing over `timed_stream`, and `doom` QEMU machine test scenario.

Left:
- Live QEMU and browser machine execution verification of the Doom module.

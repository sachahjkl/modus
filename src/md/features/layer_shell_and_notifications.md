# Layer-Shell, Standalone Notifications, and Screen Capture Sessions

## Purpose

Separate desktop shell surfaces, transient notifications, and mediated screen capture from the monolithic compositor. The compositor enforces pure mechanism: Z-band ordering, work-area subtraction, click-through hit-testing, keyboard grabs, and capture exclusion. Shell bars, launchers, lock screens, notification toasts, and capture pickers run as isolated clients over typed contracts.

## Constraints

- **Freestanding, zero-allocation contracts**: `modus:contract/wm_protocol`, `modus:contract/capture_session`, and `internal:compositor/layer_layout` run without an allocator or kernel calls.
- **No swallowed input on overlays**: a transparent container surface on the `Overlay` band must pass pointer events through every pixel outside its active cards.
- **Crash-safe geometry and focus**: when a layer client crashes or disconnects, the compositor immediately reclaims its reserved work area and releases any keyboard grab.
- **Unconditional capture privacy**: screen capture must require explicit principal consent, display a visible indicator while active, and never include the `Overlay` Z-band.

## Chosen Form

### Five Z-Bands

The compositor stacks surfaces in five fixed Z-bands from back to front:

1. `Background` (wallpapers).
2. `Bottom` (desktop widgets below windows).
3. Normal application windows (managed by `wm` between `Bottom` and `Top`).
4. `Top` (status bars, docks, launchers).
5. `Overlay` (notification toasts, command palette, consent pickers, lock screens).

Within a band, surfaces order by `map_serial`, newest on top.

### Click-Through via `Layer_Input_Region`

Each layer surface carries a fixed-capacity `Layer_Input_Region` (`LAYER_INPUT_RECT_LIMIT :: 8`) of local-space `Layer_Rect` rectangles in `modus:contract/wm_protocol`.

- `count == 0` means an empty input region: the surface is fully click-through.
- `layer_hit_test` walks `Overlay`, `Top`, `Bottom`, and `Background` in order (newest `map_serial` first) and accepts a surface only when the pointer falls inside both its solved screen rectangle and `layer_input_region_contains`.
- A transparent `Overlay` toast container sets its `Layer_Input_Region` to the exact rectangles of visible toast cards, so clicks outside a toast pass straight through to underlying windows.

### Exclusive-Zone Work Area

`layer_solve` computes the exact screen rectangle of each mapped layer surface from `anchor`, `margins`, `width`, and `height`:

- Anchoring to both `Left` and `Right` with `width == 0` stretches the surface across the available width minus horizontal margins.
- Anchoring to both `Top` and `Bottom` with `height == 0` stretches the surface across the available height minus vertical margins.
- A mapped surface anchored to one edge (or stretched along one edge) with `exclusive_zone > 0` shrinks the output `work_area` from that edge (`Top`, `Bottom`, `Left`, or `Right`). The solver clamps `work_area` width and height to at least `0`.

### Keyboard Interactivity

Each layer surface declares `Layer_Keyboard_Interactivity`:

- `None`: never receives keyboard focus.
- `On_Demand`: receives keyboard focus when explicitly activated by the user (for example by clicking a search field) and yields when unfocused or unmapped.
- `Exclusive`: grabs keyboard focus above normal windows and `On_Demand` surfaces. `layer_keyboard_target` selects the highest-level mapped `.Exclusive` surface, breaking ties by highest `map_serial`.

### Crash Reclamation

Because `layer_solve` and `layer_keyboard_target` are pure functions over the table of active, mapped `Layer_Entry` records, removing or unmapping a crashed client's entries restores the full `work_area` and releases any `.Exclusive` or `.On_Demand` grab on the next solve with zero stale state.

### Standalone Notifications Service

Notifications run in a standalone `notifications` service rather than inside `compositor`. The service opens a single `Overlay` layer surface anchored to the corner of the output with `kb_interactivity = .None` and updates its `Layer_Input_Region` whenever toast cards appear, resize, or dismiss.

### Powerbox `Screen_Capture_Session` and `xdg-desktop-portal` Mapping

`modus:contract/capture_session` defines a fixed-capacity (`MAX_CAPTURE_SESSIONS :: 8`) state machine mediated by `powerbox`:

- States: `Free` -> `Pending_Consent` -> `Active` -> `Revoked`.
- Targets: `Output`, `Window`, or `Region`, with optional audio (`include_audio`, `audio_link_id`).
- `capture_indicator_required` is `true` if and only if `capture_active_count > 0`, driving a mandatory visible indicator in the shell bar.
- `capture_layer_allowed(level)` returns `false` for `.Overlay`, ensuring lock screens, consent dialogs, and security pickers are never captured.
- `capture_revoke_all_for_caller` revokes all pending and active sessions when a client disconnects or crashes.

This contract maps 1:1 to `org.freedesktop.portal.ScreenCast` for Linux guest and desktop-portal bridges:

| `xdg-desktop-portal` ScreenCast | Modus `capture_session` |
|---|---|
| `CreateSession` + `SelectSources` | `capture_request` (`Pending_Consent`) |
| `Start` (after user consent in `powerbox`) | `capture_approve` (`Active`) |
| PipeWire stream frame delivery | Shared-buffer frame delivery (`frames_delivered`) |
| `Close` / client disconnect | `capture_revoke` / `capture_revoke_all_for_caller` (`Revoked`) |

## Refused Forms

- **Hardcoded bar and notifications in `compositor`**: mixes shell policy with mechanism and forces compositor changes for every UI update.
- **Full-surface hit-testing on `Overlay`**: blocks clicks in transparent margins around toasts and popovers.
- **Mutable cached work-area offsets**: leaks screen space when a bar crashes instead of recomputing from the active layer table.
- **Unmediated capture or capturing `Overlay`**: exposes passphrases and consent prompts to untrusted callers.

## Subtle Points and Hazards

- `Layer_Input_Region.count` comes from a client and must always be clamped to `LAYER_INPUT_RECT_LIMIT` before indexing.
- Coordinate additions (`x + width`, `y + height`) use 64-bit arithmetic in hit-testing to prevent 32-bit signed overflow on hostile rectangles.
- A revoked capture session must never transition back to `Active`; a caller must start a new consent request.

## State

- **Built**: `modus:contract/wm_protocol` (`Layer_Rect`, `Layer_Input_Region`, `layer_input_region_contains`), `modus:contract/capture_session` (`Capture_Session_Table` state machine and `Overlay` exclusion), and `internal:compositor/layer_layout` (`layer_solve`, `layer_hit_test`, `layer_keyboard_target`) with host unit tests.
- **Left**: compositor runtime integration, standalone `notifications` service, and `powerbox` capture consent UI.

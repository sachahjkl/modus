# Modus Desktop Architecture

A cohesive, capability-scoped desktop built on four decoupled planes, five typed ring protocols, and zero bolted-on application chrome.

## Why Rebuild From Zero

Today's desktop grew feature by feature (`action_bar`, `bar_edge`, `site_bar`, `window_switcher`, `start_menu`, `window_placement`, `window_resize`, `window_scroll`). That produced four structural defects:

1. **Monolithic compositor**: `compositor` mixes GPU scanout, i3 tiling policy, top bar, right-click menus, launcher, notifications, and powerbox dialogs in one process.
2. **Hardcoded chrome that lies**: right-click menus show `Minimize`/`Maximize` inside a tiling WM that has neither state; `"Open console"` calls a dead menu branch; every app renders a bottom `action_bar` whose only control is `Ctrl+P`.
3. **Static, disconnected apps**: apps like `monitor` render pre-cut snapshots instead of subscribing to live typed streams; apps cannot advertise actions, status, or text selections through a standard contract.
4. **Ad-hoc input & presentation**: shortcuts mix translated characters with physical scancodes (breaking AZERTY `Mod+1..9`), `Super` vs `Alt` is hardcoded, terminals lack shared text selection, and non-atomic buffer updates cause typing blink.

## The Four Decoupled Planes

```mermaid
flowchart TB
  subgraph Hardware["Hardware & Drivers"]
    GPU["gpu_device (VirtIO-GPU / Venus)"]
    INP["input (PS/2 + virtio-tablet)"]
    NET["frame + network"]
    AUD["sound"]
  end

  subgraph Plane1["Plane 1: Mechanism (compositor)"]
    COMP["compositor\nOutputs • Surfaces • Scene Graph • Input Router"]
  end

  subgraph Plane2["Plane 2: Policy (wm, swappable)"]
    WM["wm (modus_i3 / floating)\nTiling Tree • Workspaces • Keybinds (wm.lex)"]
  end

  subgraph Plane3["Plane 3: Session Bus & Shell"]
    BUS["session_bus (modus.bus.v1)\nPub/Sub • RPC • Actions • Launcher • Config • Metrics"]
    SHELL["shell (Layer-Shell surfaces)\nBar • Command Palette • Context Menu • Notifications • Lock"]
  end

  subgraph Plane4["Plane 4: Applications (Content Only)"]
    APPS["terminal • settings • monitor • files • clock • linux/Chromium\n(modus:ui reactive toolkit — zero mandatory chrome)"]
  end

  GPU <--> COMP
  INP --> COMP
  COMP <-->|"modus.wm.v1"| WM
  COMP <-->|"modus.layer.v1 + surface.v1 + input.v1"| SHELL
  COMP <-->|"modus.surface.v1 + modus.input.v1"| APPS
  WM <-->|"modus.bus.v1"| BUS
  SHELL <-->|"modus.bus.v1"| BUS
  APPS <-->|"modus.bus.v1"| BUS
  NET --> BUS
  AUD --> BUS
```

### Plane 1 — `compositor` (Pure Mechanism)
- **Owns**: physical outputs (EDID, refresh rate, HiDPI scale, atomic present via `gpu_device`), client surfaces (SHM / Venus GPU blobs, damage rects, frame callbacks, subsurfaces, popups), hardware cursor plane, input routing, and explicit grab state.
- **Forbids**: tiling logic, workspaces, status bars, context menus, app launching, notifications, and window-button policy.

### Plane 2 — `wm` (Swappable Policy, Data-Driven via `wm.lex`)
- **Owns**: workspace model, tiling/floating layout tree, focus policy, decoration mode negotiation (`.Server`, `.Client`, `.None`), keybinding dispatch, and the exact set of window actions valid for this WM.
- **Data-driven**: modifier (`super` or `alt`), workspace count, gaps, border width, colors, and per-app rules (`class = "chromium" -> floating = true, decoration = "client"`) live in `wm.lex` and hot-reload on save.
- **No lying UI**: `modus_i3` advertises `{Close, Toggle_Float, Toggle_Fullscreen, Move_Workspace, Split_H, Split_V}` — never `Minimize` or `Maximize`.

### Plane 3 — `session_bus` + `shell` (System Services & Layer-Shell Chrome)
- **`session_bus`** (`modus.bus.v1`): lightweight, grant-scoped typed broker (no untyped strings, no D-Bus XML). Provides:
  - **Discovery**: active services, interfaces, and schemas.
  - **Pub/Sub Topics**: `wm.state.v1` (workspaces, focused title, mode), `sys.metrics.v1` (live CPU/RAM/IPC/GPU frames at 2–10 Hz), `sys.settings.v1` (font, scale, dark/light, keymap, `wm.mod`), `sys.net.v1`, `sys.audio.v1`, `sys.notify.v1`.
  - **RPC & Actions**: `launcher.spawn(app_id, args)`, `action.list(target_surface)`, `action.invoke(target_surface, action_id)`.
- **`shell`**: ordinary client process rendering onto `compositor` via `modus.layer.v1`:
  - **Top/Bottom Bar**: subscribes to `wm.state.v1`, `sys.clock.v1`, `sys.net.v1`, `sys.audio.v1`.
  - **Single Command Palette (`Mod+P`)**: queries `action.list(focused_surface)` + `launcher.catalog()` — replaces every per-app `Ctrl+P` `action_bar`.
  - **Data-Driven Context Menu**: right-clicking a surface merges `wm.actions(surface)` + `surface.actions(x, y)`. Right-clicking empty desktop queries `launcher.pinned()` + `wm.desktop_actions()`.

### Plane 4 — Applications (Content Only)
- Render **only content** into their surface (plus optional CSD when explicitly negotiated).
- Zero mandatory status bar, zero `action_bar`, zero duplicated window controls.
- Register their commands via `action.register(...)` on `session_bus`.
- Subscribe to live reactive streams (`sys.settings.v1` for instant theme/font/keymap hot-reload; `sys.metrics.v1` for live `monitor` graphs).

## The Five Standard Protocols

All five protocols use Modus's existing primitives: caller-sized power-of-two `ring`s, page-aligned shared memory (or Venus GPU blobs), explicit kernel grants, and `#assert`-checked versioned binary headers.

| Protocol | Transport | Core Operations | Eliminates |
|---|---|---|---|
| **`modus.surface.v1`** | Ring + SHM/Venus Blob | `Create_Surface`, `Attach_Buffer(shm/blob)`, `Damage(rect)`, `Commit(serial)`, `Frame_Done(timestamp_ns)`, `Create_Popup`, `Set_Cursor_Plane`, `Configure(w, h, scale, state, serial)` + `Ack_Configure(serial)` | Ad-hoc compositor ring, resize tearing, Linux typing blink |
| **`modus.input.v1`** | Ring | `Key(phys_code, state, mods, utf8, keysym)`, `Pointer_Motion(x, y, dx, dy)`, `Pointer_Button`, `Pointer_Axis`, `Focus_In/Out`, `Clipboard_Offer(mimes[])`, `Clipboard_Request(mime -> shm)`, `Drag_Start/Drop` | Broken AZERTY `Mod+1..9`, missing text selection & clipboard |
| **`modus.wm.v1`** | Privileged Ring (`Window_Manager` grant) | Events: `Surface_Mapped`, `Surface_Unmapped`, `Client_Request`, `Hotkey(binding_id)`, `Pointer_Mod_Action`. Commands: `Begin_Tx`, `Set_Geometry`, `Set_Visibility`, `Set_Decoration`, `Set_Focus`, `Commit_Tx` | Hardcoded tiling inside `compositor` |
| **`modus.layer.v1`** | Ring (`Layer_Shell` grant) | `Create_Layer(anchor, exclusive_zone, layer, kb_interactivity)` | Hardcoded `bar_edge`, `site_bar`, `start_menu`, `window_switcher` |
| **`modus.bus.v1`** | Ring + SHM | `Publish(topic, payload)`, `Subscribe(topic)`, `Register_Actions(surface, Action_Descriptor[])`, `Invoke_Action(surface, id)`, `Call(service, method, payload)` | Dead `"Open console"`, bolted-on `action_bar`, static `monitor` |

## Explicit State Machines

### 1. Atomic Surface Commit & Resize (`modus.surface.v1`)

```mermaid
stateDiagram-v2
  [*] --> Unmapped : Create_Surface
  Unmapped --> Configured : WM sends Configure(w, h, scale, serial)
  Configured --> Mapped : Client draws back-buffer + Ack_Configure(serial) + Commit
  Mapped --> Pending_Resize : WM sends Configure(new_w, new_h, serial)
  Pending_Resize --> Mapped : Client draws new back-buffer + Ack_Configure(serial) + Commit
  Mapped --> Mapped : Client draws back-buffer + Damage + Commit -> Swap -> Frame_Done
  Mapped --> Unmapped : Destroy / Close
  Unmapped --> [*]
```

- **Invariant**: the compositor never reads a buffer while the client writes it (double-buffered back/front swap on `Commit`). This eliminates both resize flicker and typing blink.

### 2. Input Focus, Grab & Data Transfer (`modus.input.v1`)

```mermaid
stateDiagram-v2
  [*] --> Focused : WM Set_Focus(surface)
  Focused --> Selection_Drag : Pointer_Down(Left) in selectable region
  Selection_Drag --> Focused : Pointer_Up -> Clipboard_Offer(PRIMARY)
  Focused --> Popup_Grab : Create_Popup (context menu / palette)
  Popup_Grab --> Focused : Escape / Click_Outside / Action_Invoked
  Focused --> WM_Grab : Mod + Pointer_Down (move/resize)
  WM_Grab --> Focused : Pointer_Up
```

- **Keybinding rule**: WM hotkeys (`Mod+1..9`, `Mod+Shift+Q`, `Mod+Enter`) ALWAYS match **physical keycodes** (`Key_1..Key_9`, `Key_Q`, `Key_Enter`), never layout-translated characters. Text input uses the CLDR-translated UTF-8 string from `Key.utf8`. AZERTY works identically to QWERTY out of the box.

### 3. Unified Selection & Clipboard (`modus:ui` + `modus.input.v1`)
- Every text surface (`terminal`, `console`, `log`, `notes`, `settings`) embeds one shared `ui.Text_Selection` controller:
  - Left-drag selects characters/cells; double-click selects word; triple-click selects line.
  - Selection publishes a `PRIMARY` offer; `Ctrl+Shift+C` (terminal) or `Ctrl+C` (GUI) publishes a `CLIPBOARD` offer (`text/plain;charset=utf-8`).
  - `Ctrl+Shift+V` / `Ctrl+V` / middle-click requests the offer over `modus.input.v1` and receives the bytes in a read-only shared page.

## Data-Driven Configuration (`wm.lex` & `desktop.lex`)

```lex
// wm.lex — evaluated by wm at startup and hot-reloaded on change
wm {
  modifier = "alt",          // "super" | "alt" (prevents host-WM collision in VMs)
  workspaces = 9,
  gaps_inner = 6,
  gaps_outer = 6,
  border_px = 2,
  focus_follows_mouse = true,

  bindings = [
    { keys = ["mod", "return"],     action = "launcher.spawn", args = ["terminal"] },
    { keys = ["mod", "p"],          action = "shell.palette" },
    { keys = ["mod", "shift", "q"], action = "wm.close_focused" },
    { keys = ["mod", "shift", "space"], action = "wm.toggle_float" },
    { keys = ["mod", "f"],          action = "wm.toggle_fullscreen" },
    { keys = ["mod", "1..9"],       action = "wm.workspace" },
    { keys = ["mod", "shift", "1..9"], action = "wm.move_to_workspace" },
  ],

  rules = [
    { app = "chromium", floating = true, decoration = "client" },
    { app = "settings", floating = true, width = 860, height = 640 },
  ],
}
```

## Reactive Application Design (`modus:ui`)

| App | Today (Ad-Hoc) | Target (Cohesive Architecture) |
|---|---|---|
| **All apps** | Bottom `action_bar` with 1 `Ctrl+P` button | Deleted. Actions registered on `modus.bus.v1`; global `Mod+P` palette in `shell`. |
| **Right-click menu** | Hardcoded `Minimize`, `Maximize`, broken `Open console` | Dynamic menu from `wm.actions(surface)` + `surface.actions(x,y)` / `launcher.catalog()`. |
| **`monitor`** | Static pre-cut snapshot | Subscribes to `sys.metrics.v1` (2 Hz): live CPU/RAM/GPU sparklines, sortable live process table, live budget inspector. |
| **`terminal` / `console`** | No mouse text selection; typing blink in Linux | Atomic double-buffered commits + built-in `ui.Text_Selection` + `modus.input.v1` clipboard. |
| **`settings`** | Good layout, isolated | Edits typed `sys.settings.v1` + `wm.lex` keys (incl. `modifier = super/alt`, `keyboard_layout = french/us`) with instant live broadcast. |
| **`linux` guest** | Isolated `virtio_net` rings | Pumps `virtio_net` TX/RX through `network` grant + submits atomic `modus.surface.v1` commits (zero blink). |

## Phased Migration Roadmap (Zero Compatibility Layers)

1. **Phase 1 — Immediate UX & Protocol Foundations** (small, surgical, immediately testable):
   - Remove `action_bar` (`Ctrl+P` strip) from all apps; replace with single `Mod+P` palette in `compositor`/`shell`.
   - Fix right-click menu: remove `Minimize`/`Maximize` in tiling mode; wire `"Open terminal/console"` through real `root`/launcher spawn.
   - Add `tiling_modifier` (`Super` / `Alt`) to `settings` + physical-keycode workspace switching (fixes AZERTY `Mod+1..9`).
   - Add double-buffered surface swap in `linux`/`terminal` (eliminates typing blink) + `ui.Text_Selection` + clipboard copy/paste in `terminal`.
   - Wire `linux/virtio_net.fm` TX/RX pump to Modus `network` service.
2. **Phase 2 — `modus.bus.v1` & Live Reactive Apps**:
   - Introduce `session_bus` with typed `sys.metrics.v1`, `wm.state.v1`, `sys.settings.v1`, `action.*`, and `launcher.*`.
   - Rewrite `monitor` as a live reactive subscriber to `sys.metrics.v1`.
3. **Phase 3 — Split `compositor`, `wm`, and `shell`**:
   - Extract `modus.wm.v1` and `modus.layer.v1` contracts.
   - Move i3 tiling + `wm.lex` evaluator into standalone `wm` process.
   - Move top bar, command palette, context menu, and notifications into standalone `shell` process.
   - Delete obsolete bolted-on files (`action_bar.fm`, `bar_edge`, `site_bar`, hardcoded `start_menu`).

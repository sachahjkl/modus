# Tiling window manager

An i3-style tiling mode and workspace status bar inside the compositor. Each workspace holds its own layout mode and binary split tree, while preserving the existing floating desktop behavior by default.

## Purpose

A principal who works with multiple windows can arrange them without dragging borders. Keyboard shortcuts switch workspaces, split panes, move focus, swap tiles, resize splits, toggle floating or fullscreen, and open the palette or a console. The bar shows the active and occupied workspaces and the active layout mode.

## Constraints

- **Floating behavior stays available.** Workspace 1 starts in `Tiling` (`Horizontal` split) mode so the desktop boots as a tiling workstation, while workspaces 2..9 start in `Floating` mode and `Mod+t` or `Mod+Shift+Space` toggles floating anytime.
- **Zero heap allocation.** The layout engine runs freestanding in `"contextless"` procedures with fixed-capacity arrays. A single shared pool of 256 binary tree nodes holds up to 128 windows across all nine workspaces (`2 * 128 = 256`).
- **One source of focus.** The compositor keeps its focus rule: the last shown window in `order` receives keyboard input. Tiling focus changes raise that window in `order`.
- **Single in-flight resize.** A window with an active resize request (`resize_asked`, pending surface, or released surface) defers tiling refit through `tiling_refit_due` and applies the target geometry when the resize settles.
- **Super tap still opens the palette.** Because the input service sends `KEY_SUPER` press and release events without a Super modifier bit, holding Super with a chord key runs the tiling shortcut and suppresses the palette, while tapping Super alone still opens the palette.

## The chosen form

**Decoupled `Layout_Controller` protocol (`layout_controller.fm`).** The tiling engine never mutates compositor window state directly. Instead, the compositor dispatches typed `Layout_Event` records (`Window_Opened`, `Window_Closed`, `Focus_Changed`, `Work_Area_Changed`) to the active `Layout_Controller`, which emits typed `Layout_Command` records (`Set_Window_Rect`, `Set_Window_Visibility`, `Set_Focus`, `Set_Workspace`, `Set_Layout_Mode`) into a fixed-capacity `Layout_Command_List`. One executor (`layout_commands_apply` in `tiling_shell.fm`) applies those commands to `clients[]` and `order[]`. The built-in i3 engine implements this exact interface, so an external window manager module can plug in over a ring later using the same event and command records.

**Workspaces 1..9.** Each window tracks its workspace index `0..8` (default `0`, workspace 1), and the compositor tracks `desktop_workspace_index`. Switching workspace hides windows on other workspaces, partitions `order` stably so the workspace's focused window returns to front, and applies the workspace layout through `Layout_Controller`.

**Pure-data BSP layout engine (`tiling.fm`).** Each workspace stores its `Tiling_Mode` (`Floating`, `Tiling`, `Tabbed`, `Stacked`), `next_split` (`Horizontal` or `Vertical`), tree `root`, `focused_window`, and `fullscreen_window`.
- `Tiling` splits the work area recursively with 6 px outer and inner gaps, default split ratio `0.5`, clamped to `0.15..0.85`.
- `Tabbed` renders a 22 px horizontal tab strip at the top of the work area and displays only the active tiled window below it.
- `Stacked` renders stacked 22 px title headers at the top of the work area and displays only the active tiled window below them.
- `Floating` leaves windows at their floating positions unless a window is fullscreen.
- Per-window floating override (`Mod+Shift+Space`) removes a window from its workspace's BSP tree while keeping it visible above tiled windows.
- Tiled windows use pure i3 chrome with zero floating window buttons (no minimize, maximize, or close buttons) and classic i3/sway colors: focused `#285577` fill / `#4c7899` 2 px border / `#ffffff` text; focused-inactive `#5f676a` fill / `#333333` border / `#ffffff` text; unfocused `#222222` fill / `#333333` border / `#888888` text. Full floating chrome (minimize, maximize, close buttons and resize grip) renders only in Floating Desktop mode or for explicitly floating windows (`Mod+Shift+Space`).
- **Unlock session picker (`unlock/main.fm`).** The unlock screen offers a session selector (`i3` [default] vs `Desktop (Floating)`), switchable by click, `F2`, or `Left`/`Right` when focused. `unlock` persists the choice in its store (`session_mode`) and passes it to the compositor via `Act_Names` (`UNLOCK_SESSION_I3_HASH` / `UNLOCK_SESSION_FLOATING_HASH`), which configures the initial workspace layout mode while keeping the modal unlock window itself floating.
- **Desktop wallpaper (`wallpaper.fm`).** `background_build()` renders through `wallpaper_render` supporting `.Gradient` (default dark architectural `#0e131b` -> `#182433` with subtle `#1f3347` diagonal accent band so 6 px tile gaps look crisp), `.Solid`, and center-cropped cover-scaled `BGRA8888` `.Image` buffers with strict bounds checks.
- **Dark mode default (`src/library/modus/contract/settings/settings.fm`).** `choice_default()` defaults `appearance` to `.Dark` across Modus while still allowing `.Light` or `.Auto` in Settings.

**Keyboard shortcuts (`Mod` = Super).**
- `Mod+1..9` switches to workspace 1..9; `Mod+Shift+1..9` moves the focused window to workspace 1..9.
- `Mod+h` and `Mod+v` set the next split direction; `Mod+e` toggles horizontal and vertical split direction.
- `Mod+w` selects tabbed mode; `Mod+s` selects stacked mode; `Mod+t` toggles tiling and floating mode.
- `Mod+Shift+Space` toggles floating on the focused window; `Mod+f` toggles fullscreen on the focused window.
- `Mod+Left/Right/Up/Down` (and `Mod+j/k/l/;`) moves focus directionally; `Mod+Shift+Left/Right/Up/Down` (and `Mod+Shift+j/k/l/;`) swaps with the directional neighbor; `Mod+Ctrl+Left/Right/Up/Down` adjusts the nearest matching split ratio by ±5%.
- `Mod+Shift+q` closes the focused window; `Mod+d` opens the palette; `Mod+Return` launches `console`.

**Workspace and layout bar indicators.** The bar renders clickable workspace pills for active (`#285577` fill, `#4c7899` 1 px border, `#ffffff` text) and occupied inactive (`#333333` fill, `#888888` text) workspaces plus a clickable layout badge (`H`, `V`, `TAB`, `STK`, `FLT`) in `#222222` with `#4c7899` accent text that cycles layout mode. The pills use `bar.tray_item` so they work on both horizontal and vertical bar edges.

## Refused forms

- **Per-workspace node pools of 256 nodes each.** Nine pools would waste static memory when the compositor holds at most 128 windows total. One shared pool of 256 nodes is exact.
- **Modifying `bar.Workspace` in `internal:compositor/bar`.** Keeping the nine-workspace index inside the compositor module avoids breaking existing library contracts and tests.
- **Changing default workspace mode to `Tiling`.** Defaulting to `Floating` preserves existing desktop expectations and machine tests while making tiling one keypress (`Mod+t`) away.

## Subtle points

- **Release suppression for chord keys.** When a `Mod+...` shortcut consumes a key press, the compositor records the key code so its release does not leak to the focused window.
- **Tabbed and stacked hit testing.** Clicking a tab or stacked header focuses that window and re-applies layout; non-active tiled windows in `Tabbed`, `Stacked`, or `Fullscreen` mode are hidden from drawing and hit testing.
- **Drag and resize interactions.** Dragging a window or resizing a border is still refused across workspace switches.

## State

Built: pure-data BSP tiling engine and host unit tests (`tiling.fm`, `tiling_test.fm`), 9 workspaces, `Tiling` / `Tabbed` / `Stacked` / `Floating` modes, fullscreen and per-window floating toggle, `Mod` shortcuts, pure buttonless i3 chrome for tiled windows, tab/stack headers, clickable bar workspace pills and layout badge, unlock screen session picker (`i3` vs `Desktop (Floating)`), wallpaper renderer (`wallpaper.fm`, `wallpaper_test.fm`), and dark mode by default.

# System shell context menu (`trame:desktop`)

Every file manager and file browser needs the system's third-party context-menu actions (on Windows: 7-Zip, Git, VS Code,
Send to, TortoiseGit; on Linux: KIO service menus, Nemo actions, Thunar custom actions) without freezing the interface
when a slow shell extension loads.

## Irreducible constraints

- **Never block the interface thread.** Windows shell extensions load COM DLLs and touch disk during `QueryContextMenu`
  (50–300 ms). The program's menu must open at once with its own commands; the system's items appear when ready.
- **COM STA affinity on Windows.** `IShellFolder::GetUIObjectOf`, `IContextMenu::QueryContextMenu`,
  `IContextMenu2/3::HandleMenuMsg`, `InvokeCommand`, and `Release` must all run on the same STA thread, and the
  `IContextMenu` and `HMENU` must stay alive between query and invoke.
- **Stale answers dropped.** If the user opens another menu before a query returns, the older answer is ignored and its
  shell session is released.
- **No duplicate built-in verbs.** Programs already provide Open, Cut, Copy, Paste, Delete, Rename, and Properties. The
  caller supplies `exclude_verbs` so the toolkit stays generic.

## Design (`desktop.Context_Menu`)

A `desktop.Context_Menu` owns one lazy-started background worker thread (STA on Windows) and one active shell session:

1. **Idle**: no thread until the first `context_menu_query`.
2. **Querying (`serial N`)**: the interface publishes the newest request in an atomic slot. The caller supplies a
   submission procedure that starts the worker off the interface thread. The worker checks for new commands at bounded
   intervals. A replacement discards the previous queued request and releases its callback data.
3. **Active (`serial N`)**: the worker builds a plain value tree `[]Context_Item` (labels with `&` mnemonics stripped,
   excluded verbs removed, empty submenus and redundant separators trimmed), keeps the live native session tagged with
   `serial`, and calls `on_ready(user, serial, items)` on the worker thread. The caller posts the result to the UI thread
   (`ui.post`) and owns `items` (`context_items_destroy`).
4. **Invoking**: `context_menu_invoke(m, serial, id, window)` queues invocation on the worker. If `serial` no longer
   matches the active session, the invocation is ignored.
5. **Clearing / Stopping**: clear invalidates the query. The worker handles a queued click before closing the session.
   Destroy closes the request slot and releases the owner's reference. The worker releases the native session and its
   reference when it returns from the shell.

## Per-system backends

- **Windows (`context_menu_windows.fm`)**: `SHParseDisplayName` + `SHBindToParent` + `IShellFolder::GetUIObjectOf`
  for selected items (or `SHBindToObject` + `CreateViewObject` for folder background), `CreatePopupMenu`,
  `QueryContextMenu`, `IContextMenu2/3::HandleMenuMsg(WM_INITMENUPOPUP)` before walking submenus (bounded by
  `CONTEXT_MENU_MAX_DEPTH`), `GetCommandString(GCS_VERBW)` for canonical verb filtering, `MIIM_BITMAP` icon extraction
  via `GetDIBits` (converted from top-down BGRA/PARGB to straight RGBA `File_Icon`, skipping `HBMMENU_*` sentinels),
  and `InvokeCommand` on click.
- **Linux (`context_menu_linux.fm`)**: reads declarative file-manager action files on the worker using `xdg_roots()`
  and `mime_cache`:
  - KIO service menus (`<data>/kio/servicemenus/*.desktop` and `<data>/kservices5/ServiceMenus/*.desktop`),
  - Nemo actions (`<data>/nemo/actions/*.nemo_action`),
  - Thunar custom actions (`<config>/Thunar/uca.xml`).
  Matching actions expand their command lines, resolve declared `Icon` / `Icon-Name` / `<icon>` entries at 16 px via
  `theme_icon` (cached per query), and launch via `platform.launch_detached` on invoke.
- **Other systems (`context_menu_other.fm`)**: returns an empty slice immediately.

## Toolkit widget (`ui.Shell_Menu`) and `ui.file_dialog`

`ui.Shell_Menu` wraps `desktop.Context_Menu` for any `ui.menu`. It starts the worker through the chores. The request keeps
a counted link to the State that asked. Only the interface thread reads the menu owner through that link. Closing the
owner or its State invalidates delivery, including a result already posted. The widget uploads images on first draw
and returns their textures to the renderer when it clears the menu.

`ui.file_dialog` embeds a `Shell_Menu` in `File_Picker` so every program's local file browser shows system shell
actions in its row context menu without blocking menu open.

## Refused alternatives

- **Querying on the interface thread**: blocks menu open whenever a slow shell extension loads.
- **One thread per query**: breaks Windows STA lifetime between `QueryContextMenu` and `InvokeCommand`, and pays COM
  initialization on every right click.
- **Showing a native `TrackPopupMenuEx`**: breaks theme consistency, `ui.menu` type-to-filter, and seamless integration
  with the program's own commands.
- **Loading Linux `.so` file-manager plugins (Nautilus/Caja/Thunar C extensions)**: pulls GTK/Qt into a native Wayland
  process and risks crashes.

## Subtle points

- Windows menu labels use `&` for keyboard accelerators (`&Extract Here`, `Cut && Paste`). `context_menu_strip_mnemonic`
  removes single `&` and turns `&&` into `&`.
- Filtering verbs can leave leading, trailing, or consecutive separators, or submenus whose children were all removed.
  `context_items_prune` strips empty submenus first, then trims redundant separators.
- Windows `IContextMenu` items from different parent folders (e.g., flat search results) cannot share one
  `IShellFolder::GetUIObjectOf` call: only paths sharing the first item's parent folder are passed together.

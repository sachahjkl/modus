# Every menu filters what is typed

A program's author reads [docs/menus.md](../../../docs/menus.md). This file keeps why the menus type as they do
(`src/ui/popups.fm`).

## The decision

- Every menu filters what is typed: a context menu, a menu bar's, a tool bar's, a drop-down's list, a field's menu.
  `menu_open` has no option for it. The person expects the filter in every menu; a menu where a letter did something
  else was a menu that seemed broken.
- The filter is fuzzy (`fuzzy_score`, the palette's). A field at the menu's top (`search_band`) shows the letters.
  The first match is selected, so Enter chooses it.
- The field is a level's own only for level 0 and a nested menu (`menu_query_owner`). A submenu has none: its items
  come up into its menu's filter. A letter typed while submenus are open closes them and goes to the menu's field.
  The menu's level does it at its own build, before its rows (`menu_letter_waits`); a submenu built before its menu
  (a tool's menu folded into a bar's "…") leaves the letter in the queue for it.
- A level filters from its first build, then only if it built an item (`Menu_Level.filters`, `had_items`). Measured with
  its field from the first, invisible frame, it keeps its place: a field that came a frame later made it taller after its
  place was held, and it ran past the anchor it opened above. A panel opened as a menu with no item (a slider's) loses
  the field before it is shown: there is nothing to filter.
- Until something is typed, Space chooses and Left, Right, Home and End move in the menu. A filter does not start with
  a space, and Space chooses in a drop-down as in a system's. Once a letter is typed, these keys edit the field.
- A drop-down opens on its current value (`menu_select`): Enter keeps it while nothing is typed. A letter selects the
  first match instead.

## The menu bar's keys

`menu_bar_button` (`src/ui/menu_bar.fm`) takes the keyboard as Windows' and GTK's bars do: galerie's bar had only the
pointer, and a person who works with the keys could not reach its menus.

- **Access letters** come from the words: `&` marks one (Windows' and GTK's own mark: "&File", "Ed&it"); without it,
  the first letter. One way to write it, no option of the call. The letter is underlined immediately while the bar is lit
  or a menu of it opened by the keys is open, and after holding Alt alone for `MENU_BAR_ALT_DELAY_MS` (150 ms). Waiting
  150 ms and requiring `alt_alone` stops quick chords such as Alt+Up / Alt+Down (moving lines in an editor) from
  blinking underlines on every press, while holding Alt to read mnemonics still reveals them promptly. Refused:
  underlined always (noise for the pointer's user), underlined on frame 0 of Alt down (blinks on every Alt chord), a
  separate `mnemonic` argument (two places to keep in step).
- **F10 and Alt alone light the bar** (its first entry): Windows has both, GTK has F10. Alt alone counts only when
  nothing was pressed while it was down (`alt_alone`, set by the press, cleared by any other key or a press of the
  pointer, read at its release): Alt+Left is no tap. Neither is an Alt whose release the system made as the focus
  left (Alt+Tab: an Activate clears it, and an inactive window's release counts for nothing, in either order of the
  two), an Alt across a pointer leave (a window manager's Alt+drag takes the pointer, its press never comes), an Alt
  with the wheel, nor an Alt across a click whose repeats Windows sends while it is held.
- **AltGr is no Alt.** On Linux `ISO_Level3_Shift` is no `Key.Alt` (it was: a tap of it lit the bar, AltGr held
  underlined the letters); on Windows AltGr is Ctrl+Alt, and Ctrl held shows no letter. AltGr+E types € and opens
  nothing on both.
- **A widget that claims the keys keeps them** (`keys_claim`: a shortcut recorder, a terminal): Alt+letter, F10 and
  Alt alone are then its, not the bar's, until the bar is lit (by the pointer). Without that, the bar, built first, took
  Alt+F from a recorder that had to record it.
- **Windows' own menu mode is off** (`WM_SYSCOMMAND` `SC_KEYMENU`, as GLFW and SDL do): Alt or F10 let go alone
  started the system's modal menu loop on the window's menu, which then took the bar's arrows (Down opened the
  window's menu). Alt+Space still opens that menu.
- **The bar has no begin nor end**: the first entry of a build reads the keys against the last build's entries (an
  entry's box, its menu, its letter). A key that opens a menu sets `bar.open`; that entry opens it when it is built:
  an entry built before the menu that took the key opens a build later (a frame), with no state of its own across
  windows.
- **Left and Right in an open menu of the bar go to the next menu**, not to nothing: before, Left at the top level was
  swallowed. Right on an item with a submenu still opens it. **Escape** closes the menu and leaves its entry lit, the
  keys the bar's; a second Escape gives them back (Windows').
- The implicit state machine: Idle, Lit (`bar.focus`), Open (a menu of the bar); the transitions are in the head of
  `menu_bar.fm`.

## Refused

- **A mode where a typed letter selects the next item that starts with it** (`menu_open`'s `search = false`, the tool
  bar's `menu_search = false`). It was there for "a menu of a few fixed choices". The filter's first match gives the
  same, and one way to type in every menu is one thing to learn. Before 1.0 nothing is kept for compatibility: an
  option that no menu must use goes.
- **A field in each submenu.** Each level would show a band, and a letter would filter only the level the pointer left
  open. The menu's filter already reaches its submenus' items.
- **The field only once a letter is typed.** The menu would grow under the pointer at the first letter, and its hint
  ("Type to search") would no longer say what typing does.

## Submenus in context menus

- **Safe triangle aim corridor (`MENU_SUBMENU_AIM_MS`):** moving the pointer diagonally from a submenu's parent row
  across sibling items toward the open submenu holds the submenu open while the pointer advances inside the triangle
  from its departure point to the submenu's near edge. Stopping or moving away restores normal hover switching.
- **Re-opening measurement:** a freshly opened menu or submenu whose previous panel box is still cached is treated as
  unmeasured (`first := panel == nil || never_built`) so its width and screen-edge flip are always computed from its
  real rows.
- **Screen-edge flip:** a submenu that overflows the window's right edge flips to the left of its parent menu when it
  fits there or when the left side has more room, then clamps inside the window.

## Subtle points

- A panel opened as a menu with its own field (a vault's search) still has the menu's field when it builds an item.
  Once its own field has the focus, the keys are that field's (`overlay_capture_keys`).
- The menu's field takes its keys through the menu (`Search_Band_Options.owner_keys`): it never has the focus, so a
  field of the program keeps its own.

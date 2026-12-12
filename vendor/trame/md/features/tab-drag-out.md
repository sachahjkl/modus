# A tab dragged out of its bar (`ui.Tab_Out`)

A person holds a tab and drags it. At every moment, on every system, they see two things: what they carry (it follows
the pointer) and where it lands (a marker in a bar, or a new window). Before this piece each program had its own drag:
Wren `src/browser/tab_drag.fm`, classeur `src/tab_drag.fm`, and the views' docking (`ui/docking.fm`,
`ui/views_external.fm`). On Wayland without xdg-toplevel-drag, Wren started a system drag with no icon. No frame ran
while the drag blocked the thread, so nothing moved and no bar showed a marker.

## The irreducible constraints

1. Something follows the pointer from the threshold to the release. Outside a window only three things can:
   - a real window that the program moves (Windows, X11: `platform.positions_known`);
   - a real window that the compositor moves (Wayland with `xdg_toplevel_drag_v1`: `platform.drag_carry_supported`);
   - the system drag's icon (every system; on Wayland without carry it is the only one).
2. A bar shows where the tab lands, so its window must draw frames while the pointer is over it. A system drag blocks
   the thread (`drag_start`). The program draws from inside the drag: `Drag_Carry.frame`, called on each turn of the
   drag's loop on Wayland and X11, with or without a carried window.
3. Every window of the program answers at once during its own drag. The system asks synchronously, and the program's
   next frame comes only after the drag. `deliver_drop` calls a window's `Drop_Sync` while any `drag_start` of the
   thread runs, not only on the source window.
4. What a drop means belongs to the program: a tab moved, a tab adopted from another process, a folder opened. The
   toolkit says where (a bar and a gap, outside, or taken by another program) and gives the end to the program.

## The transport: chosen once, at the lift

`tab_out_transport(positions_known, carry_supported, cross_process)`:

| System | Transport | What follows the pointer |
|---|---|---|
| Windows, X11 | `Window` | a real window: `program.open` makes it when the tab leaves its bar; the toolkit moves it at each move |
| Wayland with xdg-toplevel-drag | `Carried` | a real window, attached to a system drag; the compositor moves it |
| Wayland without it | `Icon` | the drag icon: the tab over a thumbnail of its content, translucent |
| any, `cross_process` set | `Icon` | as above: only a system drag reaches another process |

`program.open` returns the source window itself for a tab alone in its window. Nothing is detached for `Icon` until
the release.

## The state machine

One `Tab_Out` per program, shared by all its windows.

| Phase | Event | Next | Effect |
|---|---|---|---|
| Idle | a press on a tab (`tab_out_signal`, `tab_out_press`) | Held | the grab: the pointer minus the tab's top left |
| Held | a move under `drag_threshold` | Held | none: a click is still possible |
| Held | the release | Idle | no end: the program's click |
| Held | a move past `drag_threshold` | Lifted | the transport chosen; `Icon`: the window's picture asked |
| Lifted | a move over a registered bar | Lifted | `place` = that bar and gap: the marker, the other tabs make room |
| Lifted | off every bar, beyond `TAB_OUT_DETACH_EM` across its own bar or out of the window | Lifted, `out` | `tab_out_run` starts the transport between frames |
| Lifted | the release over a bar | Idle | `Moved{to}` |
| Lifted | the release outside every bar | Idle | `New_Window{window, at}` |
| Lifted | a system drag that another process took | Idle | `Taken` |
| Lifted | Escape, the source window gone | Idle | `Cancelled`: nothing moves; a window opened at the lift is the program's to close |

- `out` is a flag of `Lifted`, not a phase. The transport starts once and never stops before the release. A tab that
  comes back over its own bar shows the marker there; the release gives `Moved` in its own bar, and the program
  reorders.
- A gap counts the carried tab in its own bar (the index the program has): `tab_out_shift` and the marker take the
  hole into account.
- With `Window` and `Carried`, `Moved` means "the tab leaves the window made for it": the program moves it, and that
  window closes empty. `New_Window` means "keep that window". With `Icon`, `New_Window` asks the program to open one;
  the compositor places it.
- Wayland cannot tell Escape from a release over nothing: wlroots sends `cancelled` for both, and neither gives the
  client the key or the button. Both are `New_Window`, as in Firefox and Chromium. With carry the window is already
  where the person sees it, so the result is the same.
- The pointer is read once a build of the source window, in its first `tab_out_bar`: its position, `State.buttons_down`,
  Escape. The tab's box can go (its tab left the window) and the drag goes on.
- The program hears an end only between frames (`tab_out_run`): a release read in a build waits there. The program
  changes its tabs and windows in `ended`, never in the middle of a build.

## What the person sees

| Moment | In the program's windows | Outside |
|---|---|---|
| Press | the tab pressed | none |
| Past the threshold, on its bar | the tab's slot is the marker; the others make room (`tab_out_shift`) | none |
| Over a bar (its own or another window's) | the marker at the gap (`tab_out_marker`), the tabs from the gap on moved by the tab's extent | `Window`: the window steps aside (`TAB_OUT_OFF_SCREEN`): it would hide the marker |
| Off every bar | the hole closes in its own bar | `Window` and `Carried`: the new window under the pointer; `Icon`: the icon |
| Over another program | none | the window, or the icon with the system's refusal cursor when that program refuses |
| Release | the tab in its new place | the window stays (`Window`, `Carried`) or opens (`Icon`) |
| Escape | the tab back in its place | the window made at the lift is closed by the program |

`announce` holds a sentence for a screen reader at each change (the lift, the place, the end). The program gives it to
its live region.

## The icon (`tab_out_icon`)

- The source window's frame is captured once, at the lift (`render.capture_request` on `Tab_Out.renderer`, the whole
  frame). The tab and the content are cut from it. One capture holds both, so the parts match. The content is the
  window's part beyond the bar: below a row of tabs, to the right of a sidebar.
- The tab at its size at the top, the content under it scaled to `TAB_OUT_ICON_WIDTH_PX` and cut at
  `TAB_OUT_ICON_HEIGHT_PX`, a 1 px border in the theme's border colour around the shape of both, and
  `TAB_OUT_ICON_ALPHA` over the whole. The hot spot is where the tab was held.
- The capture is asynchronous. `tab_out_run` waits up to `TAB_OUT_PICTURE_FRAMES` turns, then starts without it: a
  plate of the tab's size in the accent. The icon cannot change once the drag runs.
- The theme's colours are read in the builds (`tab_out_bar`): the icon is made between frames, where no theme is
  current.

## Keyboard

The command `Move tab to new window` (`tab_out_command` gives its text) does what a release outside does, with no
drag. The program lists it in its palette and in its tab's menu. Escape always cancels: the source window's build
reads it, and the system reads it during a system drag.

## The API

```formula
app.tab_out = {program = {payload = p, open = o, frame = f, ended = e, user = app}, renderer = &app.renderer}
// each build of each bar: its box and its tabs' edges (n + 1, client pixels, as laid out without the drag)
ui.tab_out_bar(&app.tab_out, win, bar_id, bar.rect, edges, vertical)
// each tab: its signal starts the drag; its offset makes room; true: it is the carried one (draw it dimmed or not at all)
carried := ui.tab_out_signal(&app.tab_out, win, bar_id, i, tab.id, sig)
tab_box.fixed_pos.x += ui.tab_out_shift(&app.tab_out, win, bar_id, i)
ui.tab_out_marker(&app.tab_out, win, bar_id)   // in the bar's box, after its tabs
ui.tab_out_run(&app.tab_out)                    // between frames
ui.tab_out_window_gone(&app.tab_out, win)       // a window closes
```

## Refused

- A drag icon on Windows and X11 instead of a real window: the window is what the person will get, and those systems
  allow it.
- A phase per transport: the machine is one; the transport is a value chosen at the lift, read by `tab_out_run` and
  the moves alone.
- A capture of the tab and a second capture of the content: two frames apart, they can disagree.
- Telling Escape from a release over nothing on Wayland by a timer or the last pointer position: the protocol does not
  say it, and a guess is wrong on one compositor or another.
- The program's own slot rules (Wren's pinned tabs and groups) in the toolkit: the gap is an index among the bar's
  tabs; the program maps it to its slot in `ended`, as it maps a click.

## Open

- Windows: `SHDoDragDrop` uses the system's default drop source, so no frame runs during a system drag there (only
  `cross_process` uses one on Windows). An `IDropSource` of ours, whose `QueryContinueDrag` calls `Drag_Carry.frame`,
  closes this.
- The views' docking drag (`ui.Views`, section 2.6 of [views.md](views.md)) shows nothing outside the owner window
  until the release: it can use `Tab_Out` with the `Window` transport for its External drops.
- The `Window` transport over two overlapping windows of the program picks the first registered bar under the point;
  the system's z-order is not read.
